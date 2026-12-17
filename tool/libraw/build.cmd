@echo off
rem Builds uwraw.exe (uwraw.cpp beside this file) on LibRaw for Windows
rem with Visual Studio's Build Tools, into the folder it is run from:
rem
rem   tool\libraw\build.cmd
rem
rem LibRaw's source is fetched from libraw.org and checked against the
rem sha256 below, built as a static library with its own Makefile.msvc
rem (no zlib, no libjpeg, no lcms) and with the C runtime linked in
rem (/MT), so that uwraw.exe needs no other file (spec 10.183).
setlocal
set VERSION=0.21.4
set SHA256=6be43f19397e43214ff56aab056bf3ff4925ca14012ce5a1538a172406a09e63
set HERE=%~dp0
set VS=C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools
if not exist "%VS%" set VS=C:\Program Files\Microsoft Visual Studio\2022\Enterprise
if not exist "%VS%" set VS=C:\Program Files\Microsoft Visual Studio\2022\Community
call "%VS%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1

if not exist LibRaw-%VERSION%.tar.gz curl.exe -fsSL -o LibRaw-%VERSION%.tar.gz https://www.libraw.org/data/LibRaw-%VERSION%.tar.gz || exit /b 1
certutil -hashfile LibRaw-%VERSION%.tar.gz SHA256 | findstr /i /x %SHA256% >nul
if errorlevel 1 (
  echo LibRaw-%VERSION%.tar.gz is not the file expected
  exit /b 1
)
if not exist LibRaw-%VERSION% tar.exe -xzf LibRaw-%VERSION%.tar.gz || exit /b 1

pushd LibRaw-%VERSION%
nmake /nologo /f Makefile.msvc COPT_OPT=/MT lib\libraw_static.lib || exit /b 1
popd
cl /nologo /std:c++14 /O2 /EHsc /MT /W3 /DLIBRAW_NODLL /ILibRaw-%VERSION% "%HERE%uwraw.cpp" /Fe:uwraw.exe /link LibRaw-%VERSION%\lib\libraw_static.lib || exit /b 1
echo Built uwraw.exe (LibRaw %VERSION%)
