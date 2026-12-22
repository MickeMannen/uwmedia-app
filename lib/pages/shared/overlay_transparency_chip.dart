import 'package:flutter/material.dart';
import 'package:uwmedia_app/core/hud/overlay_background.dart';

/// How transparent a dive computer's picture is behind an overlay's
/// readings, as a chip in the overlay's row of a list: "◐ 40 %". A tap
/// opens a slider in steps of 5 %, in a sheet from the bottom on a phone
/// and a panel under the chip on a wider screen (owner, 2026-12-22, from the
/// mock-ups; spec §10.260). 0 % is the picture as the page has it, 100 %
/// leaves the readings alone.
class OverlayTransparencyChip extends StatefulWidget {
  const OverlayTransparencyChip({
    required this.title,
    required this.value,
    required this.onPick,
    this.onTry,
    this.why,
    this.above,
    super.key,
  });

  /// Shown over the slider in its panel: the Overlay Generator's preview,
  /// where the page has none of its own.
  final Widget? above;

  /// Takes each share while the slider moves, for a preview that follows
  /// it; [onPick] keeps the one it is let go at.
  final void Function(double)? onTry;

  /// The overlay's name, over the slider.
  final String title;

  /// The picture's share kept, 1 (solid) to 0 (none of it).
  final double value;

  /// Takes the new share once the slider is let go. `null` while a run
  /// goes or where the pick does nothing: shown, greyed out.
  final void Function(double)? onPick;

  /// Said instead of the usual tip where the pick does nothing (a video
  /// on black, which has nothing to see through).
  final String? why;

  @override
  State<OverlayTransparencyChip> createState() =>
      _OverlayTransparencyChipState();
}

class _OverlayTransparencyChipState extends State<OverlayTransparencyChip> {
  static const _tip =
      "Picture transparency: how much of the dive computer's picture "
      'shows behind the readings. 0 % solid, 100 % only the readings.';

  /// The width of the panel under the chip on a wide screen.
  static const _panelWidth = 320.0;

  final _menu = MenuController();

  Widget _slider() {
    final slider = _TransparencySlider(
      title: widget.title,
      start: widget.value,
      onPick: (v) => widget.onPick?.call(v),
      onTry: widget.onTry,
    );
    final above = widget.above;
    return above == null
        ? slider
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [above, slider],
          );
  }

  @override
  Widget build(BuildContext context) {
    final onPick = widget.onPick;
    final phone = MediaQuery.sizeOf(context).width < 600;
    Widget chip(VoidCallback? onPressed) => Tooltip(
      message: widget.why ?? _tip,
      child: ActionChip(
        avatar: const Icon(Icons.contrast, size: 16),
        label: Text(overlayTransparencyLabel(widget.value)),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onPressed: onPick == null ? null : onPressed,
      ),
    );
    if (phone) {
      return chip(
        () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 16),
              child: _slider(),
            ),
          ),
        ),
      );
    }
    // On a wider screen a panel just under the chip, its right edge on
    // the chip's: over the list of overlays and not over the picture,
    // which a dialog in the middle of the window hid (owner on the Mac,
    // 2026-12-22). A click outside closes it.
    return MenuAnchor(
      controller: _menu,
      alignmentOffset: const Offset(-_panelWidth - 24, 4),
      style: const MenuStyle(alignment: AlignmentDirectional.bottomEnd),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
          child: SizedBox(width: _panelWidth, child: _slider()),
        ),
      ],
      builder: (context, menu, _) =>
          chip(() => menu.isOpen ? menu.close() : menu.open()),
    );
  }
}

class _TransparencySlider extends StatefulWidget {
  const _TransparencySlider({
    required this.title,
    required this.start,
    required this.onPick,
    this.onTry,
  });

  final String title;
  final double start;
  final void Function(double) onPick;
  final void Function(double)? onTry;

  @override
  State<_TransparencySlider> createState() => _TransparencySliderState();
}

class _TransparencySliderState extends State<_TransparencySlider> {
  // The transparency shown, 0 to 1, in steps of 5 %.
  late double _t = ((1 - widget.start) * 20).round() / 20;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(widget.title, style: const TextStyle(fontWeight: FontWeight.bold)),
      Text(
        'Picture transparency: 0 % solid, 100 % only the readings',
        style: TextStyle(
          fontSize: 13,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      Row(
        children: [
          Expanded(
            child: Slider(
              value: _t,
              divisions: 20,
              label: overlayTransparencyLabel(1 - _t),
              // The number follows the finger, and the picture with it
              // where the page has a preview ([onTry]).
              onChanged: (v) {
                if (v == _t) {
                  return;
                }
                setState(() => _t = v);
                widget.onTry?.call((20 - (v * 20).round()) / 20);
              },
              onChangeEnd: (v) => widget.onPick((20 - (v * 20).round()) / 20),
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              overlayTransparencyLabel(1 - _t),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    ],
  );
}
