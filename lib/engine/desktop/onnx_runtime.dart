/// ONNX Runtime called from Dart through its C interface (spec §10.283:
/// no package of a third party). The library ships beside ffmpeg in the downloads
/// (Windows, Linux); the Apple builds have none and use the system's own
/// engines. Only what a small network with fixed inputs needs: a session
/// from a model's bytes, and a run of float tensors in and out.
///
/// The C interface is one table of functions (`OrtApi`), reached by
/// position; the positions here are those of `onnxruntime_c_api.h`, which
/// only ever grows at its end, so they hold for every version from 1.0.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/core/engine/ffmpeg_commands.dart' show EngineOs;

/// The library's file name on [os].
String onnxRuntimeName(EngineOs os) => switch (os) {
  EngineOs.windows => 'onnxruntime.dll',
  EngineOs.macos => 'libonnxruntime.dylib',
  EngineOs.linux => 'libonnxruntime.so',
};

/// The library in the folder of the tools the app ships with; `null`
/// when that folder has none.
String? onnxRuntimeIn(String? bundledBinDir, EngineOs os) {
  if (bundledBinDir == null) {
    return null;
  }
  final file = p.join(bundledBinDir, onnxRuntimeName(os));
  return File(file).existsSync() ? file : null;
}

/// What ONNX Runtime said when it refused something.
class OnnxException implements Exception {
  OnnxException(this.message);

  final String message;

  @override
  String toString() => 'ONNX Runtime: $message';
}

// The positions in OrtApi of the functions used.
const _getErrorMessage = 2;
const _createEnv = 3;
const _createSession = 7;
const _createSessionFromArray = 8;
const _run = 9;
const _createSessionOptions = 10;
const _setGraphOptimizationLevel = 23;
const _setIntraOpNumThreads = 24;
const _createTensorWithData = 49;
const _getTensorMutableData = 51;
const _getTensorShapeElementCount = 64;
const _getTensorTypeAndShape = 65;
const _createCpuMemoryInfo = 69;
const _releaseEnv = 92;
const _releaseStatus = 93;
const _releaseMemoryInfo = 94;
const _releaseSession = 95;
const _releaseValue = 96;
const _releaseTensorTypeAndShapeInfo = 99;
const _releaseSessionOptions = 100;

// The interface asked for: every function above is in it, and a library
// as old as 1.10 still gives it.
const _apiVersion = 10;

final class _ApiBase extends Struct {
  external Pointer<NativeFunction<Pointer<Pointer<Void>> Function(Uint32)>>
  getApi;
  external Pointer<NativeFunction<Pointer<Utf8> Function()>> getVersionString;
}

typedef _Status = Pointer<Void>;

/// The library loaded: one for the app's life.
class OnnxRuntime {
  OnnxRuntime._(this._api, this.version);

  /// The library at [path] loaded; throws an [OnnxException] when the
  /// file is no ONNX Runtime this app can call.
  factory OnnxRuntime.open(String path) {
    final DynamicLibrary library;
    try {
      library = DynamicLibrary.open(path);
    } on ArgumentError catch (e) {
      throw OnnxException('cannot load $path: ${e.message}');
    }
    final Pointer<_ApiBase> base;
    try {
      base = library
          .lookupFunction<
            Pointer<_ApiBase> Function(),
            Pointer<_ApiBase> Function()
          >('OrtGetApiBase')();
    } on ArgumentError {
      throw OnnxException('$path is not ONNX Runtime');
    }
    final version = base.ref.getVersionString
        .asFunction<Pointer<Utf8> Function()>()()
        .toDartString();
    final api = base.ref.getApi
        .asFunction<Pointer<Pointer<Void>> Function(int)>()(_apiVersion);
    if (api == nullptr) {
      throw OnnxException('version $version is too old');
    }
    return OnnxRuntime._(api, version);
  }

  final Pointer<Pointer<Void>> _api;

  /// The library's version, as it says it ("1.32.0").
  final String version;

  Pointer<NativeFunction<T>> _at<T extends Function>(int position) =>
      (_api + position).value.cast<NativeFunction<T>>();

  // A status that is not null is an error: its message thrown, itself
  // released.
  void _check(_Status status) {
    if (status == nullptr) {
      return;
    }
    final message = _at<Pointer<Utf8> Function(_Status)>(_getErrorMessage)
        .asFunction<Pointer<Utf8> Function(_Status)>()(status)
        .toDartString();
    _release(_releaseStatus, status);
    throw OnnxException(message);
  }

  void _release(int position, Pointer<Void> what) {
    if (what != nullptr) {
      _at<Void Function(Pointer<Void>)>(position)
          .asFunction<void Function(Pointer<Void>)>()(what);
    }
  }

  /// A session of the network in [model] (the bytes of an .onnx file),
  /// run on [threads] threads of the processor.
  OnnxSession session(Uint8List model, {int threads = 2}) {
    final bytes = malloc<Uint8>(model.length);
    try {
      bytes.asTypedList(model.length).setAll(0, model);
      return _session(
        threads,
        (env, options, out) =>
            _at<
                  _Status Function(
                    Pointer<Void>,
                    Pointer<Uint8>,
                    Size,
                    Pointer<Void>,
                    Pointer<Pointer<Void>>,
                  )
                >(_createSessionFromArray)
                .asFunction<
                  _Status Function(
                    Pointer<Void>,
                    Pointer<Uint8>,
                    int,
                    Pointer<Void>,
                    Pointer<Pointer<Void>>,
                  )
                >()(env, bytes, model.length, options, out),
      );
    } finally {
      malloc.free(bytes);
    }
  }

  /// A session of the network in the .onnx file at [path], which the
  /// library reads itself: for a large network, whose bytes are then not
  /// held a second time. The path is
  /// given as the system has its paths: wide characters on Windows.
  OnnxSession sessionOfFile(String path, {int threads = 2}) {
    final Pointer<Void> name = Platform.isWindows
        ? path.toNativeUtf16().cast()
        : path.toNativeUtf8().cast();
    try {
      return _session(
        threads,
        (env, options, out) =>
            _at<
                  _Status Function(
                    Pointer<Void>,
                    Pointer<Void>,
                    Pointer<Void>,
                    Pointer<Pointer<Void>>,
                  )
                >(_createSession)
                .asFunction<
                  _Status Function(
                    Pointer<Void>,
                    Pointer<Void>,
                    Pointer<Void>,
                    Pointer<Pointer<Void>>,
                  )
                >()(env, name, options, out),
      );
    } finally {
      malloc.free(name);
    }
  }

  // A session made by [create] (given the environment, the options and
  // where the session goes), run on [threads] threads.
  OnnxSession _session(
    int threads,
    _Status Function(
      Pointer<Void> env,
      Pointer<Void> options,
      Pointer<Pointer<Void>> out,
    )
    create,
  ) {
    final out = calloc<Pointer<Void>>();
    final name = 'uwmedia'.toNativeUtf8();
    var env = nullptr.cast<Void>();
    var options = nullptr.cast<Void>();
    var info = nullptr.cast<Void>();
    try {
      // Warnings and worse (2) to the library's own log.
      _check(
        _at<_Status Function(Int32, Pointer<Utf8>, Pointer<Pointer<Void>>)>(
              _createEnv,
            )
            .asFunction<
              _Status Function(int, Pointer<Utf8>, Pointer<Pointer<Void>>)
            >()(2, name, out),
      );
      env = out.value;
      _check(
        _at<_Status Function(Pointer<Pointer<Void>>)>(_createSessionOptions)
            .asFunction<_Status Function(Pointer<Pointer<Void>>)>()(out),
      );
      options = out.value;
      _check(
        _at<_Status Function(Pointer<Void>, Int32)>(
          _setIntraOpNumThreads,
        ).asFunction<_Status Function(Pointer<Void>, int)>()(options, threads),
      );
      // Every optimisation of the graph (ORT_ENABLE_ALL).
      _check(
        _at<_Status Function(Pointer<Void>, Int32)>(_setGraphOptimizationLevel)
            .asFunction<_Status Function(Pointer<Void>, int)>()(options, 99),
      );
      _check(create(env, options, out));
      final session = out.value;
      // Tensors over the app's own memory (the device allocator, 0; the
      // default kind of memory, 0).
      try {
        _check(
          _at<_Status Function(Int32, Int32, Pointer<Pointer<Void>>)>(
            _createCpuMemoryInfo,
          ).asFunction<_Status Function(int, int, Pointer<Pointer<Void>>)>()(
            0,
            0,
            out,
          ),
        );
      } on OnnxException {
        _release(_releaseSession, session);
        rethrow;
      }
      info = out.value;
      final made = OnnxSession._(this, env, session, info);
      env = nullptr;
      info = nullptr;
      return made;
    } finally {
      _release(_releaseSessionOptions, options);
      _release(_releaseMemoryInfo, info);
      _release(_releaseEnv, env);
      calloc.free(out);
      malloc.free(name);
    }
  }
}

/// One tensor of floats given to a run: its values and its shape.
typedef OnnxInput = ({Float32List values, List<int> shape});

/// A network ready to run. [close] it when done; not for use from two
/// isolates.
class OnnxSession {
  OnnxSession._(this._runtime, this._env, this._session, this._info);

  final OnnxRuntime _runtime;
  Pointer<Void> _env;
  Pointer<Void> _session;
  Pointer<Void> _info;

  /// The network run on [inputs] (by the names the model gives its
  /// inputs): the float tensors it names [outputs], flat, in that order.
  List<Float32List> run(Map<String, OnnxInput> inputs, List<String> outputs) {
    if (_session == nullptr) {
      throw StateError('the session is closed');
    }
    final r = _runtime;
    final arena = Arena();
    final values = <Pointer<Void>>[];
    final results = arena<Pointer<Void>>(outputs.length);
    for (var i = 0; i < outputs.length; i++) {
      results[i] = nullptr;
    }
    try {
      final inputNames = arena<Pointer<Utf8>>(inputs.length);
      final inputValues = arena<Pointer<Void>>(inputs.length);
      final out = arena<Pointer<Void>>();
      var at = 0;
      for (final MapEntry(key: name, value: input) in inputs.entries) {
        final data = arena<Float>(input.values.length);
        data.asTypedList(input.values.length).setAll(0, input.values);
        final shape = arena<Int64>(input.shape.length);
        for (var k = 0; k < input.shape.length; k++) {
          shape[k] = input.shape[k];
        }
        // Floats (ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, 1).
        r._check(
          r
              ._at<
                _Status Function(
                  Pointer<Void>,
                  Pointer<Float>,
                  Size,
                  Pointer<Int64>,
                  Size,
                  Int32,
                  Pointer<Pointer<Void>>,
                )
              >(_createTensorWithData)
              .asFunction<
                _Status Function(
                  Pointer<Void>,
                  Pointer<Float>,
                  int,
                  Pointer<Int64>,
                  int,
                  int,
                  Pointer<Pointer<Void>>,
                )
              >()(
            _info,
            data,
            input.values.length * sizeOf<Float>(),
            shape,
            input.shape.length,
            1,
            out,
          ),
        );
        values.add(out.value);
        inputNames[at] = name.toNativeUtf8(allocator: arena);
        inputValues[at] = out.value;
        at++;
      }
      final outputNames = arena<Pointer<Utf8>>(outputs.length);
      for (var i = 0; i < outputs.length; i++) {
        outputNames[i] = outputs[i].toNativeUtf8(allocator: arena);
      }
      r._check(
        r
            ._at<
              _Status Function(
                Pointer<Void>,
                Pointer<Void>,
                Pointer<Pointer<Utf8>>,
                Pointer<Pointer<Void>>,
                Size,
                Pointer<Pointer<Utf8>>,
                Size,
                Pointer<Pointer<Void>>,
              )
            >(_run)
            .asFunction<
              _Status Function(
                Pointer<Void>,
                Pointer<Void>,
                Pointer<Pointer<Utf8>>,
                Pointer<Pointer<Void>>,
                int,
                Pointer<Pointer<Utf8>>,
                int,
                Pointer<Pointer<Void>>,
              )
            >()(
          _session,
          nullptr,
          inputNames,
          inputValues,
          inputs.length,
          outputNames,
          outputs.length,
          results,
        ),
      );
      final count = arena<Size>();
      final floats = arena<Pointer<Float>>();
      return [
        for (var i = 0; i < outputs.length; i++)
          () {
            r._check(
              r
                  ._at<_Status Function(Pointer<Void>, Pointer<Pointer<Void>>)>(
                    _getTensorTypeAndShape,
                  )
                  .asFunction<
                    _Status Function(Pointer<Void>, Pointer<Pointer<Void>>)
                  >()(results[i], out),
            );
            final shape = out.value;
            try {
              r._check(
                r
                    ._at<_Status Function(Pointer<Void>, Pointer<Size>)>(
                      _getTensorShapeElementCount,
                    )
                    .asFunction<
                      _Status Function(Pointer<Void>, Pointer<Size>)
                    >()(shape, count),
              );
            } finally {
              r._release(_releaseTensorTypeAndShapeInfo, shape);
            }
            r._check(
              r
                  ._at<
                    _Status Function(Pointer<Void>, Pointer<Pointer<Float>>)
                  >(_getTensorMutableData)
                  .asFunction<
                    _Status Function(Pointer<Void>, Pointer<Pointer<Float>>)
                  >()(results[i], floats),
            );
            // A copy: the tensor's memory goes with it below.
            return Float32List.fromList(floats.value.asTypedList(count.value));
          }(),
      ];
    } finally {
      for (var i = 0; i < outputs.length; i++) {
        r._release(_releaseValue, results[i]);
      }
      for (final value in values) {
        r._release(_releaseValue, value);
      }
      arena.releaseAll();
    }
  }

  /// The session let go of; a second call does nothing.
  void close() {
    _runtime
      .._release(_releaseSession, _session)
      .._release(_releaseMemoryInfo, _info)
      .._release(_releaseEnv, _env);
    _session = nullptr;
    _info = nullptr;
    _env = nullptr;
  }
}
