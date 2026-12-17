/// The Advanced page on the desktop (Python `qml/AdvancedPage.qml`): the
/// unit system, the folders of the user's files, the sensor names and the
/// external tools.
library;

import 'dart:async';
import 'dart:ffi' show Abi;

import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/engine/video_format.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/engine/desktop/tool_finder.dart';
import 'package:uwmedia_app/engine/file_picks.dart' as fs;
import 'package:uwmedia_app/engine/raw_photo.dart';
import 'package:uwmedia_app/pages/advanced/advanced_controller.dart';
import 'package:uwmedia_app/pages/shared/watermarks_section.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

/// The page's file dialogs, so that a test can answer for them.
abstract interface class AdvancedDialogs {
  Future<String?> pickFile(String initialDirectory);
  Future<String?> pickFolder(String initialDirectory);
}

class SystemAdvancedDialogs implements AdvancedDialogs {
  const SystemAdvancedDialogs();

  @override
  Future<String?> pickFile(String initialDirectory) async =>
      (await fs.openFile(initialDirectory: initialDirectory))?.path;

  @override
  Future<String?> pickFolder(String initialDirectory) =>
      fs.getDirectoryPath(initialDirectory: initialDirectory);
}

class AdvancedPage extends StatefulWidget {
  const AdvancedPage({
    super.key,
    required this.services,
    this.dialogs = const SystemAdvancedDialogs(),
    this.finder,
  });

  final AppServices services;
  final AdvancedDialogs dialogs;

  /// Finds the tools; by default on this machine.
  final ToolFinder Function()? finder;

  @override
  State<AdvancedPage> createState() => _AdvancedPageState();
}

class _AdvancedPageState extends State<AdvancedPage> {
  late final AdvancedController controller = AdvancedController(
    config: widget.services.config,
    home: widget.services.home,
    dataDir: widget.services.dataDir,
    finder: widget.finder ?? ToolFinder.forThisMachine,
    onUnitsChanged: () => widget.services.unitsRevision.value++,
    capabilities: widget.services.capabilities,
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _changeFolder(String kind) async {
    final path = await widget.dialogs.pickFolder(
      controller.dialogDir(folderDialogField(kind)),
    );
    if (path != null && mounted) {
      controller.setFolder(kind, path);
    }
  }

  Future<void> _changeTool(String tool) async {
    final path = await widget.dialogs.pickFile(
      controller.dialogDir(toolDirField),
    );
    if (path == null || !mounted) {
      return;
    }
    final error = await controller.setTool(tool, path);
    if (error != null && mounted) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Not a valid $tool executable'),
          content: Text(error),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  Widget _row(
    String label,
    String value,
    VoidCallback onChange,
    VoidCallback onReset,
  ) => Row(
    spacing: 8,
    children: [
      SizedBox(width: 140, child: Text(label)),
      Expanded(
        child: Tooltip(
          message: value,
          child: Text(
            controller.shown(value),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ),
      OutlinedButton(onPressed: onChange, child: const Text('Change…')),
      TextButton(onPressed: onReset, child: const Text('Reset')),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      return PageFrame(
        title: 'Settings',
        maxWidth: 820,
        children: [
          SectionCard(
            title: 'Units',
            children: [
              Tooltip(
                message:
                    'Depths, pressures and temperatures everywhere in the app: '
                    'overlays, Log Viewer, Dive Profile Builder. The dive logs '
                    'stay as recorded.',
                child: DropdownButton<UnitSystem>(
                  value: c.units,
                  items: [
                    for (final system in UnitSystem.values)
                      DropdownMenuItem(
                        value: system,
                        child: Text(system.label),
                      ),
                  ],
                  onChanged: (v) => c.units = v!,
                ),
              ),
            ],
          ),
          SectionCard(
            title: 'Locations',
            children: [
              _row(
                'Layouts',
                c.layoutsDirText,
                () => _changeFolder('layouts'),
                () => c.resetFolder('layouts'),
              ),
              _row(
                'Templates',
                c.templatesDirText,
                () => _changeFolder('templates'),
                () => c.resetFolder('templates'),
              ),
              _row(
                'Color profiles',
                c.colorDirText,
                () => _changeFolder('color'),
                () => c.resetFolder('color'),
              ),
            ],
          ),
          WatermarksSection(services: widget.services),
          // What the Color page's videos are written as (owner,
          // 2026-12-04; spec §10.169).
          SectionCard(
            title: 'Video format',
            children: [
              DropdownButton<VideoFormat>(
                key: const ValueKey('video format'),
                value: c.videoFormat,
                items: [
                  for (final format in VideoFormat.values)
                    DropdownMenuItem(value: format, child: Text(format.label)),
                ],
                onChanged: (v) => c.videoFormat = v!,
              ),
              const MutedHint(videoFormatHint, more: videoFormatMore),
            ],
          ),
          // Whose white balance a RAW photo is developed with (owner,
          // 2026-12-15; spec §10.180): only where the RAW data is
          // developed, not where the camera's JPEG inside is read.
          if (rawDeveloper != null)
            SectionCard(
              title: 'RAW photos',
              children: [
                SegmentedButton<bool>(
                  key: const ValueKey('raw balance'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: true,
                      label: Text("The app's white balance"),
                    ),
                    ButtonSegment(value: false, label: Text("The camera's")),
                  ],
                  selected: {c.rawOwnBalance},
                  onSelectionChanged: (picked) =>
                      c.rawOwnBalance = picked.first,
                ),
                const MutedHint(rawBalanceHint, more: rawBalanceMore),
              ],
            ),
          if (widget.services.capabilities.nativeVideo &&
              widget.services.capabilities.externalTools)
            SectionCard(
              title: 'Video engine',
              children: [
                DropdownButton<String>(
                  key: const ValueKey('video engine'),
                  value: c.videoEngine,
                  items: [
                    for (final MapEntry(:key, :value)
                        in videoEngineLabels.entries)
                      DropdownMenuItem(value: key, child: Text(value)),
                  ],
                  onChanged: (v) => c.videoEngine = v!,
                ),
                // One line, the rest behind its info mark (0.2 fixing
                // FIX12: the whole text was too long).
                MutedHint(
                  'What writes the videos.',
                  more: widget.services.capabilities.nativeFrames
                      ? videoEngineMacText
                      : videoEngineWindowsText,
                ),
              ],
            ),
          if (widget.services.capabilities.externalTools)
            SectionCard(
              title: 'External tools',
              children: [
                _row(
                  'FFmpeg',
                  c.ffmpegPathText,
                  () => _changeTool(toolFfmpeg),
                  () => c.resetTool(toolFfmpeg),
                ),
                _row(
                  'ExifTool',
                  c.exiftoolPathText,
                  () => _changeTool(toolExiftool),
                  () => c.resetTool(toolExiftool),
                ),
                // Only where the download has no tools (owner, 2026-11-30).
                if (noBundledTools) const MutedText(externalToolsNote),
              ],
            ),
          if (c.statusText.isNotEmpty) MutedText(c.statusText),
        ],
      );
    },
  );
}

/// The Tank Sensor Names window: names, order, add, scan, save.

/// Whether the download for this machine comes without FFmpeg and
/// ExifTool (roadmap v0.2.0 E7): an Intel Mac and Linux on ARM, for which
/// the tools' release has none.
bool get noBundledTools =>
    Abi.current() == Abi.macosX64 || Abi.current() == Abi.linuxArm64;

/// What the External tools card says where the download has no tools
/// (owner, 2026-11-30: shown only there), and that FFmpeg must be 9 or
/// later (roadmap v0.2.0 E6).
const externalToolsNote =
    'This download does not include FFmpeg and ExifTool: install them '
    'yourself and set their paths here if they are not found. On a Mac: '
    'brew install ffmpeg exiftool; on Ubuntu or Debian: sudo apt install '
    'ffmpeg libimage-exiftool-perl. Use FFmpeg 9 or later: an older one '
    'writes videos with shifted colours.';

/// What the Video engine card says behind its info mark, on a Mac.
const videoEngineMacText =
    'What writes the videos of the Color and Resize pages and of the '
    'Overlay Generator. The native engine is macOS\'s own (AVFoundation): '
    'faster, and it leaves the Mac free for other work, and is used unless '
    'FFmpeg is chosen here; it reads no MKV or AVI. The previews and the metadata use FFmpeg and ExifTool either way.';

/// The same on Windows.
const videoEngineWindowsText =
    'What writes the videos of the Color and Resize pages. The native '
    'engine is Windows\' own (Media Foundation): it works on the graphics '
    'card and is many times faster, and is used unless FFmpeg is chosen '
    'here. A video it cannot read or write (some cameras\' 10-bit H.264, '
    'HDR, a video shot on its side, HEVC without Windows\' HEVC Video '
    'Extensions, a crop window that moves) is written by FFmpeg in the '
    'same run, and the run says so. The Overlay Generator, the previews '
    'and the metadata use FFmpeg and ExifTool either way.';
