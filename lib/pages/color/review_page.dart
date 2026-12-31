/// The Review page of the Color page (spec §10.261): every photo picked,
/// each as the run will write it, and the colour of any one of them
/// changed for it alone, or copied to the others. Opened over the Color
/// page with two photos or more; a wide window has the chosen photo's
/// choices beside the grid, a phone below it. A photo clicked twice is
/// shown large over the grid (owner, 2026-12-26; spec §10.277). The
/// chosen photo also has the Adjust sliders and a part of it to keep, in
/// a shape and zoomed in, for it alone (owner, 2026-12-27; spec §10.281).
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/color/color_adjust.dart';
import 'package:uwmedia_app/core/color/color_profiles.dart';
import 'package:uwmedia_app/core/color/color_styles.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/core/metadata/raw_files.dart';
import 'package:uwmedia_app/pages/color/color_controller.dart';
import 'package:uwmedia_app/pages/color/color_page.dart'
    show pictureShapeLabels;
import 'package:uwmedia_app/pages/color/photo_choices.dart';
import 'package:uwmedia_app/pages/shared/loading_icon.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

/// The width from which the chosen photo stands beside the grid.
const reviewWideFrom = 820.0;

class ColorReviewPage extends StatefulWidget {
  const ColorReviewPage({
    super.key,
    required this.controller,
    required this.phone,
  });

  final ColorController controller;

  /// A phone's page offers the phone's few profiles (spec §10.211).
  final bool phone;

  @override
  State<ColorReviewPage> createState() => _ColorReviewPageState();
}

class _ColorReviewPageState extends State<ColorReviewPage> {
  ColorController get c => widget.controller;
  String? _chosen;
  final _checked = <String>{};
  bool _ownOnly = false;

  // The photo shown large over the grid, and the last touch of a card:
  // a second one on the same card soon after is a double click. Taken
  // here and not by a double-tap recogniser, which would hold back every
  // single touch for as long.
  String? _large;
  String? _touched;
  final _sinceTouch = Stopwatch();

  void _touch(String path) {
    final twice =
        _touched == path &&
        _sinceTouch.isRunning &&
        _sinceTouch.elapsed <= kDoubleTapTimeout;
    setState(() {
      _chosen = path;
      if (twice) {
        _large = path;
        _touched = null;
      } else {
        _touched = path;
        _sinceTouch
          ..reset()
          ..start();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    final photos = c.reviewPhotos;
    final shown = c.shownPath;
    _chosen = photos.contains(shown)
        ? shown
        : (photos.isEmpty ? null : photos.first);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([c, c.review, c.reviewLarge]),
    builder: (context, _) {
      final photos = c.reviewPhotos;
      final chosen = photos.contains(_chosen)
          ? _chosen
          : (photos.isEmpty ? null : photos.first);
      // The photo chosen is made first, its card's picture before the
      // others of it (owner, 2026-12-23).
      if (chosen != null) {
        c.review.prefer(chosen, c.choiceFor(chosen));
      }
      final shown = [
        for (final path in photos)
          if (!_ownOnly || c.hasOwnChoice(path)) path,
      ];
      return Scaffold(
        appBar: AppBar(
          title: Text('Review ${photos.length} photos'),
          leading: IconButton(
            key: const ValueKey('review back'),
            tooltip: 'Back to the Color page',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilterChip(
                key: const ValueKey('review own only'),
                label: const Text('Own colour only'),
                selected: _ownOnly,
                onSelected: (on) => setState(() => _ownOnly = on),
              ),
            ),
          ],
        ),
        body: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= reviewWideFrom;
            final large = shown.contains(_large) ? _large : null;
            final grid = large == null
                ? _grid(shown, chosen, wide: wide)
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      // Kept under it: the grid is where it was after.
                      _grid(shown, chosen, wide: wide),
                      _largePicture(large),
                    ],
                  );
            final panel = chosen == null
                ? const SizedBox.shrink()
                : _panel(chosen, photos, wide: wide, single: large != null);
            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: grid),
                  SizedBox(width: 400, child: panel),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: grid),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight * 0.55),
                  child: panel,
                ),
              ],
            );
          },
        ),
      );
    },
  );

  // One photo over the whole grid, as it will be saved; a touch, the
  // cross or Escape brings the grid back.
  Widget _largePicture(String path) {
    final choice = c.choiceFor(path);
    // Its own picture, as large as a screen; the grid's small one until
    // that is made (owner on the Mac, 2026-12-26).
    final sharp = c.reviewLarge.picture(path, choice);
    // While it is made (a slider moved, a profile chosen): the small one
    // as it is now, else what was shown before, so that the photo never
    // goes away and a slider is seen to act as it moves (spec §10.282).
    final image =
        sharp ??
        c.review.picture(path, choice) ??
        c.reviewLarge.latest(path) ??
        c.review.latest(path);
    final loading = sharp == null && !c.reviewLarge.failed(path);
    void close() => setState(() => _large = null);
    final cut = c.cutFor(path);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, box) => Listener(
            // The scroll wheel zooms in and out (spec §10.281).
            onPointerSignal: (event) {
              if (event is PointerScrollEvent && image != null) {
                _setCut(
                  path,
                  cutZoomed(
                    cut,
                    image.width,
                    image.height,
                    cut.zoom * math.exp(-event.scrollDelta.dy / 300),
                  ),
                );
              }
            },
            child: GestureDetector(
              key: const ValueKey('review large'),
              behavior: HitTestBehavior.opaque,
              onTap: close,
              // A drag moves the photo under its window, two fingers zoom.
              onScaleStart: (_) => _zoomAtStart = cut.zoom,
              onScaleUpdate: image == null
                  ? null
                  : (d) => _dragLarge(path, image, d, box.biggest),
              child: _largeBody(path, choice, image, cut, loading, close),
            ),
          ),
        ),
      ),
    );
  }

  double _zoomAtStart = 1;

  void _setCut(String path, PictureCut cut) {
    if (cut != c.cutFor(path)) {
      c.setOwnCut([path], cut);
    }
  }

  // The large photo dragged or pinched: its window moved the other way,
  // by the drag's share of the picture as it is shown.
  void _dragLarge(
    String path,
    ui.Image image,
    ScaleUpdateDetails d,
    Size view,
  ) {
    final w = image.width;
    final h = image.height;
    var cut = c.cutFor(path);
    if (d.pointerCount > 1) {
      cut = cutZoomed(cut, w, h, _zoomAtStart * d.scale);
    }
    final part = cutShare(cut, w, h);
    final shown = applyBoxFit(
      BoxFit.contain,
      Size(part.width * w, part.height * h),
      Size(
        math.max(1, view.width - 2 * _largePadding),
        math.max(1, view.height - 2 * _largePadding),
      ),
    ).destination;
    if (shown.width > 0 && shown.height > 0) {
      cut = cutDragged(
        cut,
        w,
        h,
        dx: d.focalPointDelta.dx / shown.width,
        dy: d.focalPointDelta.dy / shown.height,
      );
    }
    _setCut(path, cut);
  }

  static const _largePadding = 12.0;

  Widget _largeBody(
    String path,
    PhotoChoice choice,
    ui.Image? image,
    PictureCut cut,
    bool loading,
    VoidCallback close,
  ) {
    return ColoredBox(
      color: const Color(0xFF14171A),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.all(_largePadding),
            child: image == null
                ? const Center(
                    child: Icon(
                      Icons.hourglass_top,
                      size: 28,
                      color: Colors.white38,
                    ),
                  )
                : cutImage(image, cut, BoxFit.contain),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: IconButton.filledTonal(
              key: const ValueKey('review large close'),
              tooltip: 'Back to all photos',
              icon: const Icon(Icons.close),
              onPressed: close,
            ),
          ),
          Positioned(
            left: 16,
            bottom: 12,
            child: MutedText(
              '${p.basename(path)} · ${_choiceText(choice)}'
              '${cut.cuts ? ' · ${_zoomText(cut)}' : ''}',
              size: 13,
            ),
          ),
          // The sharp picture is still being made: what is shown is the
          // small one (owner on Windows, 2026-12-28: "we need to show
          // that it is still loading").
          if (loading)
            const Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: Center(
                child: DecoratedBox(
                  key: ValueKey('review large loading'),
                  decoration: BoxDecoration(
                    color: Color(0xCC000000),
                    borderRadius: BorderRadius.all(Radius.circular(16)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Icon(
                          Icons.hourglass_top,
                          size: 16,
                          color: Colors.white70,
                        ),
                        Text(
                          'Loading the full picture…',
                          style: TextStyle(fontSize: 13, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _zoomText(PictureCut cut) => '${(cut.zoom * 100).round()} %';

  static String _choiceText(PhotoChoice choice) =>
      choice.style == null ? choice.look : '${choice.look} · ${choice.style}';

  Widget _grid(List<String> photos, String? chosen, {required bool wide}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              // The mark alone: the line that said the run's colour and how
              // many photos differ is gone (owner on the Mac, 2026-12-27;
              // spec §10.278).
              InfoTip(
                key: const ValueKey('review large tip'),
                widget.phone
                    ? 'Tap a photo twice to see it large.'
                    : 'Double-click a photo to see it large.',
              ),
              const Spacer(),
              if (c.review.waiting > 0) ...[
                const Icon(
                  Icons.hourglass_top,
                  key: ValueKey('review loading'),
                  size: 16,
                  color: Colors.white54,
                ),
                const SizedBox(width: 4),
                MutedText('${c.review.waiting} loading', size: 13),
              ],
            ],
          ),
        ),
        Expanded(
          child: photos.isEmpty
              ? const Center(
                  child: MutedText('No photo has a colour of its own.'),
                )
              : GridView.builder(
                  key: const ValueKey('review grid'),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: wide ? 220 : 130,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: wide ? 0.95 : 0.8,
                  ),
                  itemCount: photos.length,
                  itemBuilder: (_, i) =>
                      _card(photos[i], chosen: photos[i] == chosen, wide: wide),
                ),
        ),
      ],
    );
  }

  Widget _card(String path, {required bool chosen, required bool wide}) {
    final choice = c.choiceFor(path);
    final own = c.hasOwnChoice(path);
    final name = p.basenameWithoutExtension(path);
    return Material(
      key: ValueKey('review card $name'),
      color: chosen ? const Color(0xFF2B3A4A) : const Color(0xFF1F2328),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _touch(path),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 4,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _picture(path, choice, chosen: chosen),
                    if (own)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          key: ValueKey('review own $name'),
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0A35E),
                            shape: BoxShape.circle,
                            border: Border.all(width: 2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                children: [
                  if (wide)
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: Checkbox(
                        key: ValueKey('review check $name'),
                        value: _checked.contains(path),
                        onChanged: (on) => setState(
                          () => on == true
                              ? _checked.add(path)
                              : _checked.remove(path),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: mutedText),
                    ),
                  ),
                ],
              ),
              Text(
                _choiceText(choice),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: own ? const Color(0xFFF0A35E) : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _picture(String path, PhotoChoice choice, {bool chosen = false}) {
    final ui.Image? image =
        c.review.picture(path, choice) ?? c.review.latest(path);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF3A3A3A),
        borderRadius: BorderRadius.circular(6),
        border: chosen ? Border.all(color: accent, width: 2) : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: image == null
            ? Center(
                child: c.review.failed(path)
                    ? const MutedText('Not readable')
                    : const Icon(
                        Icons.hourglass_top,
                        size: 28,
                        color: Colors.white38,
                      ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  // A part kept is shown whole, in its shape.
                  if (c.cutFor(path).cuts)
                    cutImage(image, c.cutFor(path), BoxFit.contain)
                  else
                    RawImage(image: image, fit: BoxFit.cover),
                  if (isRawPath(path))
                    const Positioned(right: 5, bottom: 5, child: RawBadge()),
                ],
              ),
      ),
    );
  }

  // The chosen photo, large, and its colour to change.
  // With [single] one photo is shown large: the buttons for every photo
  // are not there, and Done goes back to all the photos (owner,
  // 2026-12-27; spec §10.281 (e)).
  Widget _panel(
    String path,
    List<String> photos, {
    required bool wide,
    bool single = false,
  }) {
    // Under the grid (a phone upright) the choices are one low row each,
    // moved sideways, as on the Color page: in rows of their own they
    // took the grid's room (owner on the Galaxy S25, 2026-12-31; spec
    // §10.289).
    _low = !wide;
    final choice = c.choiceFor(path);
    final looks = widget.phone ? c.lookList : c.everyLook;
    final styled = choice.look != ColorController.lookOff;
    void set(PhotoChoice next) => c.setOwnChoice([path], next);
    final checked = _checked.where(photos.contains).toList();
    return Material(
      color: const Color(0xFF1B1F24),
      child: ListView(
        key: const ValueKey('review panel'),
        padding: const EdgeInsets.all(16),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              p.basename(path),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const _Label('Correction'),
          _tiles([
            for (final look in looks)
              _tile(
                key: 'review look $look',
                label: profileLabel(look),
                image: c.review.picture(path, (
                  look: look,
                  style: choice.style,
                  strength: choice.strength,
                )),
                picked: choice.look == look,
                onTap: () => set((
                  look: look,
                  style: choice.style,
                  strength: choice.strength,
                )),
              ),
          ]),
          const _Label('Style'),
          if (!styled)
            const MutedText('A style goes over the correction: choose one.')
          else ...[
            _tiles([
              for (final name in c.styleList)
                _tile(
                  key: 'review style $name',
                  label: name,
                  image: c.review.picture(path, (
                    look: choice.look,
                    style: name == colorStyleNone ? null : name,
                    strength: choice.strength,
                  )),
                  picked: (choice.style ?? colorStyleNone) == name,
                  onTap: () => set((
                    look: choice.look,
                    style: name == colorStyleNone ? null : name,
                    strength: choice.strength,
                  )),
                ),
            ]),
            if (choice.style != null)
              StyleStrengthSlider(
                key: const ValueKey('review strength'),
                value: choice.strength,
                onChanged: (v) =>
                    set((look: choice.look, style: choice.style, strength: v)),
              ),
          ],
          ..._adjust(path, on: styled),
          ..._crop(path, c.review.picture(path, choice)),
          const SizedBox(height: 8),
          // Under the styles, above Done (owner on the Mac, 2026-12-27;
          // spec §10.278): every photo back to the Color page's colour,
          // and this photo's colour for every photo.
          if (!single)
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('review reset all'),
                    onPressed: c.ownChoiceCount == 0 ? null : c.clearOwnChoices,
                    child: const Text('Reset All'),
                  ),
                ),
                Expanded(
                  child: FilledButton.tonal(
                    key: const ValueKey('review use for all'),
                    onPressed: () =>
                        c.useForAll(choice, adjust: c.adjustFor(path)),
                    child: const Text('Apply to All'),
                  ),
                ),
              ],
            ),
          if (wide && !single && checked.isNotEmpty) ...[
            const SizedBox(height: 8),
            FilledButton.tonal(
              key: const ValueKey('review use for checked'),
              onPressed: () {
                final adjust = c.adjustFor(path);
                c
                  ..setOwnChoice(checked, choice)
                  ..setOwnAdjust(checked, adjust);
              },
              child: Text('Use it for the ${checked.length} checked'),
            ),
          ],
          const SizedBox(height: 8),
          FilledButton(
            key: const ValueKey('review done'),
            onPressed: single
                ? () => setState(() => _large = null)
                : () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  // The Adjust sliders for this photo alone (spec §10.281): they start
  // where its profile's stand, and "Reset" takes them there again.
  List<Widget> _adjust(String path, {required bool on}) {
    final adjust = c.adjustFor(path);
    return [
      SizedBox(
        height: 34,
        child: Row(
          children: [
            const Expanded(child: _Label('Adjust')),
            if (c.hasOwnAdjust(path))
              TextButton(
                key: const ValueKey('review reset adjustments'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => c.clearOwnAdjust(path),
                child: const Text('Reset'),
              ),
          ],
        ),
      ),
      if (!on)
        const MutedText('The sliders adjust the correction: choose one.')
      else
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Column(
            children: [
              for (final slider in c.photoAdjustSliders)
                ReviewAdjustSlider(
                  key: ValueKey('review adjust row ${slider.id} $path'),
                  slider: slider,
                  value: adjust.valueOf(slider),
                  onChanged: (v) {
                    c.setOwnAdjust([path], adjust.withValue(slider, v));
                    // The values passed on the way are not made.
                    final now = c.choiceFor(path);
                    c.review.dropWaiting(path, keep: now);
                    c.reviewLarge.dropWaiting(path, keep: now);
                  },
                ),
            ],
          ),
        ),
    ];
  }

  // The part of this photo that is kept (spec §10.281): a shape, and how
  // far it is zoomed in. [image] is the photo's small picture, for its
  // size; nothing to set until it is made.
  List<Widget> _crop(String path, ui.Image? image) {
    final cut = c.cutFor(path);
    final on = image != null;
    return [
      SizedBox(
        height: 34,
        child: Row(
          spacing: 6,
          children: [
            const _Label('Crop'),
            InfoTip(
              key: const ValueKey('review crop tip'),
              widget.phone
                  ? 'Zoom in to keep a part of the photo, in the shape '
                        'chosen. Tap the photo twice to see it large: drag '
                        'it there to choose the part, and pinch to zoom.'
                  : 'Zoom in to keep a part of the photo, in the shape '
                        'chosen. Double-click the photo to see it large: '
                        'drag it there to choose the part, and zoom with '
                        'the scroll wheel or a pinch.',
            ),
            const Spacer(),
            if (cut.cuts)
              TextButton(
                key: const ValueKey('review crop reset'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => c.setOwnCut([path], const PictureCut()),
                child: const Text('Whole photo'),
              ),
          ],
        ),
      ),
      Wrap(
        key: const ValueKey('review shape'),
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final (shape, label) in pictureShapeLabels)
            // No bars around a photo.
            if (shape != ShareShape.portraitBars)
              ChoiceChip(
                key: ValueKey('review shape ${shape.name}'),
                label: Text(label),
                selected: cut.shape == shape,
                // Another shape's window is another window: the largest.
                onSelected: on
                    ? (_) => c.setOwnCut([path], PictureCut(shape: shape))
                    : null,
              ),
        ],
      ),
      Row(
        children: [
          const Text('Zoom', style: TextStyle(fontSize: 13)),
          Expanded(
            child: Slider(
              key: const ValueKey('review zoom'),
              value: cut.zoom,
              min: 1,
              max: 1 / minCropSize,
              onChanged: on
                  ? (zoom) => _setCut(
                      path,
                      cutZoomed(cut, image.width, image.height, zoom),
                    )
                  : null,
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              _zoomText(cut),
              key: const ValueKey('review zoom value'),
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 13, color: mutedText),
            ),
          ),
        ],
      ),
    ];
  }

  var _low = false;

  /// A choice's small picture where the panel is under the grid.
  static const lowTileWidth = 60.0;
  static const lowTileHeight = 40.0;

  Widget _tiles(List<Widget> tiles) => Padding(
    padding: EdgeInsets.only(bottom: _low ? 4 : 8),
    child: _low
        ? SizedBox(
            // The picture, the gap and the name's line at the size the
            // system's text setting gives it.
            height:
                lowTileHeight +
                4 +
                MediaQuery.textScalerOf(context).scale(12) * 1.5,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: tiles.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) => tiles[i],
            ),
          )
        : Wrap(spacing: 8, runSpacing: 8, children: tiles),
  );

  Widget _tile({
    required String key,
    required String label,
    required ui.Image? image,
    required bool picked,
    required VoidCallback onTap,
  }) => colorChoiceTile(
    side: _low ? lowTileWidth : 68,
    height: _low ? lowTileHeight : null,
    key: ValueKey(key),
    label: label,
    image: image,
    picked: picked,
    onTap: onTap,
  );
}

/// [image] with only the part [cut] keeps of it, fitted as [fit]; the
/// whole picture when nothing is cut.
Widget cutImage(ui.Image image, PictureCut cut, BoxFit fit) => !cut.cuts
    ? RawImage(image: image, fit: fit)
    : CustomPaint(
        key: const ValueKey('cut picture'),
        painter: _CutPainter(image, cut, fit),
        size: Size.infinite,
      );

class _CutPainter extends CustomPainter {
  _CutPainter(this.image, this.cut, this.fit);

  final ui.Image image;
  final PictureCut cut;
  final BoxFit fit;

  @override
  void paint(Canvas canvas, Size size) {
    final crop = cut.cropOf(image.width, image.height);
    final part = crop == null
        ? Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble())
        : Rect.fromLTWH(
            crop.x.toDouble(),
            crop.y.toDouble(),
            crop.width.toDouble(),
            crop.height.toDouble(),
          );
    final fitted = applyBoxFit(fit, part.size, size);
    canvas.drawImageRect(
      image,
      Alignment.center.inscribe(fitted.source, part),
      Alignment.center.inscribe(fitted.destination, Offset.zero & size),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CutPainter old) =>
      !identical(old.image, image) || old.cut != cut || old.fit != fit;
}

/// One of the Adjust sliders for one photo: its name, the slider and the
/// value; the value is set as the slider moves (owner, 2026-12-28: "fine
/// tune is not possible"; spec §10.282).
class ReviewAdjustSlider extends StatefulWidget {
  const ReviewAdjustSlider({
    super.key,
    required this.slider,
    required this.value,
    required this.onChanged,
  });

  final ColorAdjustSlider slider;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<ReviewAdjustSlider> createState() => _ReviewAdjustSliderState();
}

class _ReviewAdjustSliderState extends State<ReviewAdjustSlider> {
  double? _moving;

  @override
  Widget build(BuildContext context) {
    final value = _moving ?? widget.value;
    return SizedBox(
      height: 26,
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(
              widget.slider.label,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Expanded(
            child: Slider(
              key: ValueKey('review adjust ${widget.slider.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              value: value,
              min: widget.slider.least,
              max: 1,
              divisions: widget.slider.divisions,
              onChanged: (v) {
                setState(() => _moving = v);
                widget.onChanged(v);
              },
              onChangeEnd: (v) => setState(() => _moving = null),
            ),
          ),
          SizedBox(
            width: 34,
            child: Text(
              colorAdjustText(value),
              key: ValueKey('review adjust ${widget.slider.id} value'),
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 13, color: mutedText),
            ),
          ),
        ],
      ),
    );
  }
}

/// A choice shown as a small picture with its name under it (the Color
/// page's profiles and styles, and the Review page's). The picture is
/// [side] wide and as high, or [height] where that is given.
Widget colorChoiceTile({
  Key? key,
  required String label,
  required ui.Image? image,
  required bool picked,
  required VoidCallback? onTap,
  double side = 68,
  double? height,
}) => InkWell(
  key: key,
  borderRadius: BorderRadius.circular(10),
  onTap: onTap,
  child: SizedBox(
    width: side,
    child: Column(
      spacing: 4,
      children: [
        Container(
          width: side,
          height: height ?? side,
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(
            border: Border.all(
              color: picked ? accent : Colors.transparent,
              width: 2.5,
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          decoration: BoxDecoration(
            color: const Color(0xFF3A3A3A),
            borderRadius: BorderRadius.circular(10),
          ),
          child: image == null
              ? Center(
                  child: AppIconMark(size: math.min(36, (height ?? side) - 8)),
                )
              : RawImage(image: image, fit: BoxFit.cover),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: picked ? FontWeight.w600 : null,
            color: picked ? null : mutedText,
          ),
        ),
      ],
    ),
  ),
);

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    ),
  );
}

/// How strongly the style is laid over, in percent; the value is set
/// when the slider is let go (each value makes the pictures again).
class StyleStrengthSlider extends StatefulWidget {
  const StyleStrengthSlider({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final double value;
  final ValueChanged<double> onChanged;

  @override
  State<StyleStrengthSlider> createState() => StyleStrengthSliderState();
}

class StyleStrengthSliderState extends State<StyleStrengthSlider> {
  double? _moving;

  @override
  Widget build(BuildContext context) {
    final value = _moving ?? widget.value;
    return StyleStrength(
      value: value,
      onChanged: (v) => setState(() => _moving = v),
      onChangeEnd: (v) {
        setState(() => _moving = null);
        widget.onChanged(v);
      },
    );
  }
}

/// The style's strength: a label with the percent, and the slider.
class StyleStrength extends StatelessWidget {
  const StyleStrength({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Text('Strength', style: TextStyle(fontSize: 13)),
      Expanded(
        child: Slider(
          value: value,
          divisions: 20,
          label: '${(value * 100).round()} %',
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ),
      SizedBox(
        width: 44,
        child: Text(
          '${(value * 100).round()} %',
          textAlign: TextAlign.end,
          style: const TextStyle(fontSize: 13, color: mutedText),
        ),
      ),
    ],
  );
}

/// "RAW" in a picture's lower right corner: the photo is a RAW file
/// (owner, 2026-12-23).
class RawBadge extends StatelessWidget {
  const RawBadge({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: const ValueKey('raw badge'),
    decoration: BoxDecoration(
      color: const Color(0xB3000000),
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      child: Text(
        'RAW',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: Colors.white,
        ),
      ),
    ),
  );
}
