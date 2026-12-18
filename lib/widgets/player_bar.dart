/// The bar a video is played from, under its picture (spec §10.189): the
/// time, the buttons to play and to step by, and the speed. One look for
/// the Color page's preview and for the Video page.
library;

import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/theme.dart';

/// The speeds a video is played at, as the bar offers them.
const playSpeeds = [(0.5, '½×'), (1.0, '1×'), (2.0, '2×')];

/// The width from which the bar is one row; under it the time and the
/// speed stand over the buttons.
const playerBarOneRowFrom = 620.0;

/// The tip of the switch that shows a video's overlays in the preview
/// (spec §10.190, §10.221).
const overlaysSwitchTip =
    'Shows the overlays in the preview, still and playing; the run writes '
    'them either way';

/// The width from which [PlayerBar.leading] stands beside the speed also
/// where the bar is two rows.
const playerBarLeadingBesideFrom = 480.0;

class PlayerBar extends StatelessWidget {
  const PlayerBar({
    required this.name,
    required this.playing,
    required this.time,
    required this.onPlay,
    this.total,
    this.playTip,
    this.onFrameBack,
    this.onFrameOn,
    this.onPrevious,
    this.onNext,
    this.partSteps = false,
    this.keysHint = false,
    this.speed = 1,
    this.onSpeed,
    this.leading = const [],
    this.trailing = const [],
    this.compact = false,
    this.frameSteps = true,
    super.key,
  });

  /// The start of each control's key: "[name] play", "[name] frame back",
  /// "[name] frame on", "[name] previous", "[name] next", "[name] time"
  /// and "[name] speed".
  final String name;
  final bool playing;

  /// Where the video stands, and its length.
  final String time;
  final String? total;

  /// Null while nothing can be played.
  final VoidCallback? onPlay;
  final String? playTip;
  final VoidCallback? onFrameBack;
  final VoidCallback? onFrameOn;

  /// To the part before and to the next one; shown with [partSteps].
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final bool partSteps;

  /// Whether the tips name the arrow keys that step a frame (a computer).
  final bool keysHint;

  final double speed;

  /// Null where no speed is offered.
  final ValueChanged<double>? onSpeed;

  /// What stands just before the speed, beside it also where the bar is
  /// two rows and there is room (owner on Windows, 2026-12-18: "Overlays"
  /// to the left of the speed, to save space).
  final List<Widget> leading;

  /// What stands at the bar's end, after the speed.
  final List<Widget> trailing;

  /// One low row with no frame around it (a phone on its side).
  final bool compact;

  /// Whether a frame back and a frame on are offered beside the play
  /// button.
  final bool frameSteps;

  Widget _round(String what, IconData icon, String tip, VoidCallback? press) =>
      IconButton.filledTonal(
        key: ValueKey('$name $what'),
        icon: Icon(icon),
        tooltip: tip,
        visualDensity: compact ? VisualDensity.compact : null,
        onPressed: press,
      );

  Widget _play() => IconButton.filled(
    key: ValueKey('$name play'),
    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
    iconSize: compact ? 24 : 30,
    style: compact
        ? null
        : IconButton.styleFrom(minimumSize: const Size(64, 52)),
    visualDensity: compact ? VisualDensity.compact : null,
    tooltip: playing ? 'Pause' : (playTip ?? 'Play'),
    onPressed: onPlay,
  );

  List<Widget> _buttons() => [
    if (partSteps)
      _round(
        'previous',
        Icons.skip_previous,
        'To the start of the part before',
        onPrevious,
      ),
    if (frameSteps)
      _round(
        'frame back',
        Icons.chevron_left,
        keysHint ? 'One frame back (the left arrow)' : 'One frame back',
        onFrameBack,
      ),
    _play(),
    if (frameSteps)
      _round(
        'frame on',
        Icons.chevron_right,
        keysHint ? 'One frame on (the right arrow)' : 'One frame on',
        onFrameOn,
      ),
    if (partSteps)
      _round('next', Icons.skip_next, 'To the start of the next part', onNext),
  ];

  Widget _time() => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Text(
        time,
        key: ValueKey('$name time'),
        style: TextStyle(
          fontSize: compact ? 15 : 24,
          fontWeight: FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      if (total != null) ...[
        const SizedBox(width: 6),
        Text(
          'of $total',
          style: const TextStyle(
            color: mutedText,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ],
  );

  Widget? _speed() => onSpeed == null
      ? null
      : SegmentedButton<double>(
          key: ValueKey('$name speed'),
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          segments: [
            for (final (value, label) in playSpeeds)
              ButtonSegment(
                value: value,
                label: Text(label),
                tooltip: value == 1
                    ? 'The video\'s own speed'
                    : value < 1
                    ? 'Half the speed'
                    : 'Twice the speed',
              ),
          ],
          selected: {playSpeeds.any((s) => s.$1 == speed) ? speed : 1.0},
          onSelectionChanged: (picked) => onSpeed!(picked.first),
        );

  @override
  Widget build(BuildContext context) {
    final speed = _speed();
    if (compact) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [..._buttons(), _time()],
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardBackground,
        border: Border.all(color: cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: LayoutBuilder(
          builder: (context, box) {
            final end = [...leading, ?speed, ...trailing];
            if (box.maxWidth >= playerBarOneRowFrom) {
              // The buttons in the bar's middle, whatever stands at its
              // two ends.
              return Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      heightFactor: 1,
                      child: FittedBox(fit: BoxFit.scaleDown, child: _time()),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: _buttons(),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      heightFactor: 1,
                      child: Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.end,
                        children: end,
                      ),
                    ),
                  ),
                ],
              );
            }
            // Beside the speed where it fits; on a phone in its own row
            // with what stands at the end.
            final besideSpeed = box.maxWidth >= playerBarLeadingBesideFrom;
            final ending = [if (!besideSpeed) ...leading, ...trailing];
            return Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        heightFactor: 1,
                        child: FittedBox(fit: BoxFit.scaleDown, child: _time()),
                      ),
                    ),
                    if (besideSpeed)
                      for (final item in leading) ...[
                        const SizedBox(width: 8),
                        item,
                      ],
                    if (speed != null) ...[const SizedBox(width: 8), speed],
                  ],
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 12,
                    children: _buttons(),
                  ),
                ),
                // What stands at the bar's end has a row of its own
                // here, and a second one where a phone is too narrow
                // (owner on an iPhone, 2026-12-16: "Original" stood
                // partly outside the screen).
                if (ending.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: ending,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
