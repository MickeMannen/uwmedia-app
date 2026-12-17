/// The page for one video, opened over the Color page (owner,
/// 2026-12-11 and 2026-12-15: sketch D1 of `docs/design/video-page.md`
/// on a wide window, the list of the parts beside the picture, and D2
/// on a narrow one and a phone; spec §10.167, §10.168, §10.177): the
/// picture, under it one timeline with small pictures of the video and the parts the run keeps
/// as bands, and the buttons that add, split and remove a part at the
/// mark. The Color page keeps the colour, the overlays, the output and
/// the run; this page works on the same [ColorController].
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/engine/video_parts.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/pages/color/color_controller.dart';
import 'package:uwmedia_app/pages/color/subject_stage.dart';
import 'package:uwmedia_app/pages/color/subject_stage_page.dart';
import 'package:uwmedia_app/widgets/player_bar.dart';
import 'package:uwmedia_app/widgets/section_card.dart';
import 'package:uwmedia_app/widgets/video_timeline.dart';

/// The timeline's height on the page: the ruler holds the pictures.
const videoPageTimelineHeight = 96.0;

/// From this width of the page on, the list of the parts stands beside
/// the picture (sketch D1); under it the page is sketch D2.
const videoPageListFrom = 900.0;

/// The width of the list of the parts.
const videoPageListWidth = 250.0;

/// The timeline's height on a phone held on its side, where the picture
/// has the room.
const videoPageTimelineHeightSide = 56.0;

/// How many pictures of the video lie along the timeline.
const videoPagePictures = 16;
const videoPagePicturesPhone = 8;

/// The height of a phone's box for the part's line and the buttons.
const videoPageControlsHeight = 176.0;

class VideoPage extends StatefulWidget {
  const VideoPage({
    required this.controller,
    required this.beginStage,
    required this.endStage,
    this.desktop = true,
    this.units = UnitSystem.metric,
    super.key,
  });

  /// The units the depth beside the timeline's curve is written in.
  final UnitSystem units;

  final ColorController controller;

  /// The stage of "Follow a subject…" for the part chosen, with what
  /// ends the watch on it; `null` when there is none to open. Its steps
  /// are shown in this page (spec §10.171), and [endStage] hands it back
  /// with whether what was made is kept.
  final Future<({SubjectStage stage, void Function() unwatch})?> Function()
  beginStage;
  final void Function(
    SubjectStage stage,
    void Function() unwatch, {
    required bool keep,
  })
  endStage;

  /// A computer: the keys work, and there is room for more pictures.
  final bool desktop;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  final _keys = FocusNode(debugLabel: 'the video page');
  List<ui.Image> _pictures = const [];
  bool _gone = false;

  // How far the timeline is zoomed in: 1 shows the whole video. The
  // stretch shown lies around the mark, held inside the video.
  double _zoom = 1;
  static const _maxZoom = 64.0;

  // The stretch of the video the timeline shows.
  ({double from, double until}) get _view {
    final length = c.videoSeconds;
    if (_zoom <= 1 || length <= 0) {
      return (from: 0, until: length);
    }
    final span = length / _zoom;
    final from = (c.scrubSeconds - span / 2).clamp(0.0, length - span);
    return (from: from, until: from + span);
  }

  void _zoomBy(double factor) => _zoomTo(_zoom * factor);

  void _zoomTo(double zoom) {
    // No closer than two seconds across the line.
    final most = c.videoSeconds <= 2 ? 1.0 : c.videoSeconds / 2;
    final next = zoom.clamp(1.0, most < _maxZoom ? most : _maxZoom);
    if (next != _zoom) {
      setState(() => _zoom = next);
    }
  }

  // Two fingers on the timeline zoom it (a phone, a trackpad's touch
  // screen): where each finger is, and what the zoom and the fingers'
  // distance were when the second came down. While two are down the
  // timeline does not move the mark or a part's end.
  final _fingers = <int, Offset>{};
  double _pinchFrom = 1;
  double _pinchSpan = 0;
  bool get _pinching => _fingers.length >= 2;

  double _span() {
    final at = _fingers.values.take(2).toList();
    return (at[0] - at[1]).distance;
  }

  void _fingerDown(PointerDownEvent event) {
    _fingers[event.pointer] = event.position;
    if (_fingers.length == 2) {
      _pinchFrom = _zoom;
      _pinchSpan = _span();
    }
  }

  void _fingerMoved(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) {
      return;
    }
    _fingers[event.pointer] = event.position;
    if (_pinching && _pinchSpan > 8) {
      _zoomTo(_pinchFrom * _span() / _pinchSpan);
    }
  }

  void _fingerUp(PointerEvent event) => _fingers.remove(event.pointer);

  // The stage of "Follow a subject…" while its steps take the page's
  // place.
  ({SubjectStage stage, void Function() unwatch})? _following;
  bool _opening = false;

  Future<void> _follow() async {
    if (_opening || _following != null) {
      return;
    }
    _opening = true;
    try {
      await c.pausePlay();
      final begun = await widget.beginStage();
      if (begun == null) {
        return;
      }
      if (_gone) {
        widget.endStage(begun.stage, begun.unwatch, keep: false);
        return;
      }
      setState(() => _following = begun);
    } finally {
      _opening = false;
    }
  }

  void _followed(bool keep) {
    final begun = _following;
    if (begun == null) {
      return;
    }
    setState(() => _following = null);
    widget.endStage(begun.stage, begun.unwatch, keep: keep);
    _keys.requestFocus();
  }

  ColorController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPictures());
  }

  Future<void> _loadPictures() async {
    final pictures = await c.timelinePictures(
      widget.desktop ? videoPagePictures : videoPagePicturesPhone,
    );
    if (_gone) {
      for (final picture in pictures) {
        picture.dispose();
      }
      return;
    }
    setState(() => _pictures = pictures);
  }

  @override
  void dispose() {
    _gone = true;
    // The page closed under the stage: nothing of it is taken.
    if (_following case final begun?) {
      widget.endStage(begun.stage, begun.unwatch, keep: false);
    }
    for (final picture in _pictures) {
      picture.dispose();
    }
    _keys.dispose();
    super.dispose();
  }

  // On a computer: the space bar plays and stops, the arrows go a frame
  // back and on.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!widget.desktop ||
        event is KeyUpEvent ||
        FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space && event is KeyDownEvent) {
      if (c.canPlay || c.playing) {
        unawaited(c.togglePlay());
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (c.scrubEnabled && !c.isRunning) {
        unawaited(c.stepFrames(key == LogicalKeyboardKey.arrowLeft ? -1 : 1));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // To the start of the part before the mark, or of the one after it;
  // the video's start or end where there is none.
  void _toPart({required bool next}) {
    final at = c.scrubSeconds;
    final starts = [for (final part in c.partList) part.start];
    const near = 0.05;
    final to = next
        ? starts.firstWhere((s) => s > at + near, orElse: () => c.videoSeconds)
        : starts.lastWhere((s) => s < at - near, orElse: () => 0);
    unawaited(c.scrubToSeconds(to));
  }

  Widget _top(BuildContext context) => Row(
    children: [
      // A phone has no room for the word.
      if (widget.desktop)
        TextButton.icon(
          key: const ValueKey('video page back'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back, size: 18),
          label: const Text('Color'),
        )
      else
        IconButton(
          key: const ValueKey('video page back'),
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back to Color',
        ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          c.videoName ?? '',
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
      ),
      Flexible(
        child: MutedText(
          c.partsText,
          key: const ValueKey('video page parts'),
          maxLines: 1,
        ),
      ),
      const SizedBox(width: 12),
      FilledButton(
        key: const ValueKey('video page done'),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Done'),
      ),
    ],
  );

  Widget _player() {
    final image = c.playOriginal && !c.playing && c.originalImage != null
        ? c.originalImage
        : c.previewImage;
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: image == null
            ? (c.previewLoading
                  ? const SizedBox.square(
                      dimension: 28,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const MutedText('No picture of this video'))
            : GestureDetector(
                key: const ValueKey('video page picture'),
                onTap: c.canPlay || c.playing ? c.togglePlay : null,
                child: AspectRatio(
                  aspectRatio: image.width / image.height,
                  child: RawImage(image: image, fit: BoxFit.contain),
                ),
              ),
      ),
    );
  }

  // The bar the video is played from (spec §10.189).
  Widget _transport({bool compact = false}) {
    final on = c.scrubEnabled && !c.isRunning;
    return PlayerBar(
      name: 'video page',
      compact: compact,
      playing: c.playing,
      time: partClock(c.scrubSeconds),
      total: partClock(c.videoSeconds),
      onPlay: c.canPlay || c.playing ? c.togglePlay : null,
      playTip: widget.desktop
          ? 'Play from the mark (the space bar)'
          : 'Play from the mark',
      keysHint: widget.desktop,
      onFrameBack: on ? () => c.stepFrames(-1) : null,
      onFrameOn: on ? () => c.stepFrames(1) : null,
      partSteps: !compact,
      onPrevious: on ? () => _toPart(next: false) : null,
      onNext: on ? () => _toPart(next: true) : null,
      speed: c.playSpeed,
      onSpeed: compact ? null : (speed) => c.playSpeed = speed,
      trailing: [
        if (!compact && c.hasPlayLayers)
          Tooltip(
            message: 'Draws the overlays while the video plays',
            child: FilterChip(
              key: const ValueKey('video page overlays'),
              label: const Text('Overlays'),
              selected: c.playOverlays,
              onSelected: (on) => c.playOverlays = on,
            ),
          ),
        if (!compact)
          Tooltip(
            message: 'Shows the video without the colour correction',
            child: FilterChip(
              key: const ValueKey('video page original'),
              label: const Text('Original'),
              selected: c.playOriginal,
              onSelected: (on) => c.playOriginal = on,
            ),
          ),
      ],
    );
  }

  Widget _timeline({double height = videoPageTimelineHeight}) {
    final chosen = c.trimmed ? c.part : null;
    final view = _view;
    final line = VideoTimeline(
      key: const ValueKey('video page timeline'),
      seconds: c.videoSeconds,
      position: c.scrubSeconds,
      from: view.from,
      until: view.until,
      partStart: chosen?.start,
      partEnd: chosen?.end,
      others: [
        for (final part in c.partList)
          if (part != chosen) part,
      ],
      marked: c.markedAt,
      pictures: _pictures,
      depths: c.videoDepths,
      depthText: (metres) =>
          '${depth(metres, widget.units).toStringAsFixed(1)} '
          '${depthLabel(widget.units)}',
      height: height,
      enabled: c.scrubEnabled && !c.isRunning,
      onSeek: (seconds) {
        if (!_pinching) {
          unawaited(c.scrubToSeconds(seconds, dragged: true));
        }
      },
      onPart: c.canTrim
          ? (start, end) {
              if (!_pinching) {
                c.setPart(start, end);
              }
            }
          : null,
    );
    return Row(
      children: [
        Expanded(
          // The wheel zooms around the mark; a double touch shows the
          // whole video again.
          child: Listener(
            key: const ValueKey('video page timeline touch'),
            onPointerDown: _fingerDown,
            onPointerMove: _fingerMoved,
            onPointerUp: _fingerUp,
            onPointerCancel: _fingerUp,
            onPointerSignal: (signal) {
              if (signal is PointerScrollEvent && signal.scrollDelta.dy != 0) {
                _zoomBy(signal.scrollDelta.dy < 0 ? 1.25 : 0.8);
              }
            },
            child: GestureDetector(
              onDoubleTap: _zoom > 1 ? () => setState(() => _zoom = 1) : null,
              child: line,
            ),
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: const ValueKey('timeline zoom in'),
              icon: const Icon(Icons.zoom_in, size: 20),
              tooltip: 'Zoom in on the timeline, around the mark',
              visualDensity: VisualDensity.compact,
              onPressed: () => _zoomBy(2),
            ),
            IconButton(
              key: const ValueKey('timeline zoom out'),
              icon: const Icon(Icons.zoom_out, size: 20),
              tooltip: 'Zoom out',
              visualDensity: VisualDensity.compact,
              onPressed: _zoom > 1 ? () => _zoomBy(0.5) : null,
            ),
          ],
        ),
      ],
    );
  }

  static const _followTip = 'Follow a subject: the picture keeps it in view';
  static const _splitTip = 'Makes two parts of this one, divided at the mark';
  static const _playWrittenTip =
      'Plays what will be written: the parts one after the other';

  String get _markTip => c.markedAt == null
      ? 'Marks one end of a part to keep; mark its other end next'
      : 'Makes the part between the place marked and the mark: '
            'at least ${minPartSeconds.toStringAsFixed(0)} s away, '
            'with no other part between';

  String get _markedText => c.markedPartHere == null
      ? 'Marked at ${partClock(c.markedAt!)}'
      : 'Marked at ${partClock(c.markedAt!)}: "Mark" makes '
            '${partClock(c.markedPartHere!.start)} to '
            '${partClock(c.markedPartHere!.end)}';

  // A phone: every button has a place of its own and keeps it, greyed
  // where it has nothing to do, so that none moves under the finger
  // while the video plays and parts are marked (owner, 2026-12-17: the
  // buttons "are jumping around"; spec §10.209). One line of text over
  // them says what is chosen.
  Widget _phoneControls() {
    final index = c.partIndex;
    final on = !c.isRunning;
    final marked = c.markedAt != null;
    const tight = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    Widget word(String text) =>
        FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1));
    Widget slot(String tip, Widget button) => Expanded(
      child: SizedBox(
        height: 40,
        child: Tooltip(message: tip, child: button),
      ),
    );
    final Widget said;
    if (marked) {
      said = MutedText(
        _markedText,
        key: const ValueKey('video page marked'),
        maxLines: 1,
      );
    } else if (index != null) {
      said = Row(
        spacing: 8,
        children: [
          Text(
            'Part ${index + 1} of ${c.partList.length}',
            key: const ValueKey('video page part'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Expanded(
            child: Text(
              '${c.partText}, '
              '${c.partFollowed(index) ? 'a subject is followed' : 'no subject followed'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    } else {
      said = const Row(
        children: [
          Expanded(
            child: MutedText(
              'The whole video is written.',
              key: ValueKey('video page whole'),
              maxLines: 1,
            ),
          ),
          InfoTip(
            '"Mark" where a part starts and again where it ends keeps only '
            'that part.',
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        SizedBox(
          height: 28,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: said,
          ),
        ),
        Row(
          spacing: 8,
          children: [
            // One place for the two: inside a part it is split, outside
            // every part a place is marked (spec §10.185, §10.186).
            if (c.markInPart)
              slot(
                _splitTip,
                FilledButton.tonalIcon(
                  key: const ValueKey('split part'),
                  style: tight,
                  onPressed: c.canSplitHere ? c.splitHere : null,
                  icon: const Icon(Icons.content_cut, size: 18),
                  label: word('Split'),
                ),
              )
            else
              slot(
                _markTip,
                FilledButton.icon(
                  key: const ValueKey('mark part'),
                  style: tight,
                  onPressed: c.canMarkHere ? c.markHere : null,
                  icon: const Icon(Icons.flag_outlined, size: 18),
                  label: word('Mark'),
                ),
              ),
            slot(
              'Forgets the place marked',
              OutlinedButton.icon(
                key: const ValueKey('cancel mark'),
                style: tight,
                onPressed: marked ? c.cancelMark : null,
                icon: const Icon(Icons.undo, size: 18),
                label: word('Undo'),
              ),
            ),
            slot(
              'Removes the part chosen',
              FilledButton.tonalIcon(
                key: const ValueKey('remove part'),
                style: tight,
                onPressed: c.canRemovePart ? c.removePart : null,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: word('Remove'),
              ),
            ),
          ],
        ),
        Row(
          spacing: 8,
          children: [
            slot(
              'The part chosen starts at the mark',
              OutlinedButton(
                key: const ValueKey('video page start here'),
                style: tight,
                onPressed: on && index != null ? c.partStartHere : null,
                child: word('Start here'),
              ),
            ),
            slot(
              'The part chosen ends at the mark',
              OutlinedButton(
                key: const ValueKey('video page end here'),
                style: tight,
                onPressed: on && index != null ? c.partEndHere : null,
                child: word('End here'),
              ),
            ),
            slot(
              _followTip,
              FilledButton.tonalIcon(
                key: const ValueKey('video page follow'),
                style: tight,
                onPressed: on && c.canFollowSubject ? _follow : null,
                icon: Icon(
                  c.hasSubject ? Icons.check : Icons.center_focus_weak,
                  size: 18,
                ),
                label: word('Follow'),
              ),
            ),
            SizedBox.square(
              dimension: 40,
              child: IconButton(
                key: const ValueKey('video page follow off'),
                onPressed: on && c.hasSubject ? c.stopFollowingSubject : null,
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Stop following',
              ),
            ),
          ],
        ),
        SizedBox(
          height: 40,
          child: Row(
            spacing: 8,
            children: [
              // Half the row each, whatever stands in the other half.
              Expanded(
                child: Tooltip(
                  message: _playWrittenTip,
                  child: OutlinedButton.icon(
                    key: const ValueKey('play written'),
                    style: tight.copyWith(
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 12),
                      ),
                    ),
                    onPressed: c.canPlay && !c.playing ? c.playWritten : null,
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: word('Play the result'),
                  ),
                ),
              ),
              // What comes and goes stands last, where it moves nothing.
              if (c.partList.length > 1 && c.partsFaded)
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Tooltip(
                        message: 'Between two parts',
                        child: SegmentedButton<PartJoin>(
                          key: const ValueKey('part join'),
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: const [
                            ButtonSegment(
                              value: PartJoin.cut,
                              label: Text('A cut'),
                            ),
                            ButtonSegment(
                              value: PartJoin.fade,
                              label: Text('A fade'),
                            ),
                          ],
                          selected: {c.partJoin},
                          onSelectionChanged: on
                              ? (picked) => c.partJoin = picked.first
                              : null,
                        ),
                      ),
                    ),
                  ),
                )
              else if (!c.partsJoined && c.partList.isNotEmpty)
                const Expanded(
                  child: MutedText(
                    'One part on this system.',
                    key: ValueKey('video page one part'),
                    size: 11,
                    maxLines: 2,
                  ),
                )
              else
                const Spacer(),
            ],
          ),
        ),
      ],
    );
  }

  // With the way to drop the subject again beside it: a phone's Color
  // page has neither any more (owner, 2026-12-17; spec §10.206 (c)).
  Widget _followButton() => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 4,
    children: [
      Tooltip(
        message: _followTip,
        child: FilledButton.tonalIcon(
          key: const ValueKey('video page follow'),
          onPressed: c.isRunning ? null : _follow,
          icon: Icon(
            c.hasSubject ? Icons.check : Icons.center_focus_weak,
            size: 18,
          ),
          label: const Text('Follow'),
        ),
      ),
      if (c.hasSubject)
        IconButton(
          key: const ValueKey('video page follow off'),
          onPressed: c.isRunning ? null : c.stopFollowingSubject,
          icon: const Icon(Icons.close, size: 18),
          tooltip: 'Stop following',
        ),
    ],
  );

  // The parts as a list beside the picture (sketch D1): each with its
  // times, its length and whether a subject is followed in it; a click
  // chooses the part and shows its start.
  Widget _partList() {
    final parts = c.partList;
    final chosen = c.partIndex;
    const figures = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    return SizedBox(
      key: const ValueKey('video page list'),
      width: videoPageListWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Text('Parts', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(
            child: parts.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: MutedText(
                      'None: the whole video is written.',
                      key: ValueKey('video page list empty'),
                    ),
                  )
                : ListView(
                    children: [
                      for (final (index, part) in parts.indexed)
                        ListTile(
                          key: ValueKey('video page row $index'),
                          dense: true,
                          selected: index == chosen,
                          selectedTileColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.12),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                          ),
                          leading: Text('${index + 1}', style: figures),
                          minLeadingWidth: 16,
                          title: Text(
                            '${partClock(part.start)} to '
                            '${partClock(part.end)}',
                            style: figures,
                          ),
                          subtitle: Text(
                            '${(part.end - part.start).toStringAsFixed(1)} s, '
                            '${c.partFollowed(index) ? 'a subject is followed' : 'no subject followed'}',
                          ),
                          onTap: c.isRunning ? null : () => c.choosePart(index),
                        ),
                    ],
                  ),
          ),
          if (c.canFollowSubject && chosen != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: _followButton(),
            ),
        ],
      ),
    );
  }

  Widget _partLine({required bool listed}) {
    final index = c.partIndex;
    if (index == null) {
      // The whole video can have its subject followed too.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          MutedText(
            'The whole video is written. To write only a part of it, '
            'put the mark where the part starts and press "Mark", '
            'then where it ends and press "Mark" again.',
            key: const ValueKey('video page whole'),
          ),
          if (c.canFollowSubject) _followButton(),
        ],
      );
    }
    final on = !c.isRunning;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 4,
      children: [
        Text(
          'Part ${index + 1} of ${c.partList.length}',
          key: const ValueKey('video page part'),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        Text(c.partText),
        // Beside the picture this is said in the list.
        if (!listed)
          MutedText(
            c.partFollowed(index)
                ? 'a subject is followed'
                : 'no subject followed',
          ),
        TextButton(
          key: const ValueKey('video page start here'),
          onPressed: on ? c.partStartHere : null,
          child: const Text('Start here'),
        ),
        TextButton(
          key: const ValueKey('video page end here'),
          onPressed: on ? c.partEndHere : null,
          child: const Text('End here'),
        ),
        if (c.canFollowSubject && !listed) _followButton(),
      ],
    );
  }

  // One of the two is shown, the one the mark's place allows (owner,
  // 2026-12-16: side by side, one of them greyed, they read as the same
  // thing; spec §10.185): inside a part it is split at the mark; outside
  // every part "Mark" keeps the place, as one end of a part, and pressed
  // again at another place makes the part between the two (owner,
  // 2026-12-16: "we should only have mark"; spec §10.186).
  Widget _buttons() => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    runSpacing: 4,
    children: [
      if (c.markInPart)
        Tooltip(
          message: _splitTip,
          child: FilledButton.tonalIcon(
            key: const ValueKey('split part'),
            onPressed: c.canSplitHere ? c.splitHere : null,
            icon: const Icon(Icons.content_cut, size: 18),
            label: const Text('Split'),
          ),
        )
      else
        Tooltip(
          message: _markTip,
          child: FilledButton.icon(
            key: const ValueKey('mark part'),
            onPressed: c.canMarkHere ? c.markHere : null,
            icon: const Icon(Icons.flag_outlined, size: 18),
            label: const Text('Mark'),
          ),
        ),
      if (c.markedAt != null) ...[
        // A few words: a line of text here took the picture's room on a
        // phone (owner, 2026-12-17: "is the text label needed?"). What
        // to do next is the button's tip.
        MutedText(_markedText, key: const ValueKey('video page marked')),
        Tooltip(
          message: 'Forgets the place marked',
          child: TextButton.icon(
            key: const ValueKey('cancel mark'),
            onPressed: c.cancelMark,
            icon: const Icon(Icons.undo, size: 18),
            label: const Text('Undo'),
          ),
        ),
      ],
      if (c.partList.isNotEmpty)
        FilledButton.tonalIcon(
          key: const ValueKey('remove part'),
          onPressed: c.canRemovePart ? c.removePart : null,
          icon: const Icon(Icons.delete_outline, size: 18),
          label: const Text('Remove'),
        ),
      Tooltip(
        message: _playWrittenTip,
        child: OutlinedButton.icon(
          key: const ValueKey('play written'),
          onPressed: c.canPlay && !c.playing ? c.playWritten : null,
          icon: const Icon(Icons.play_arrow, size: 18),
          label: const Text('Play the result'),
        ),
      ),
      if (c.partList.length > 1 && c.partsFaded) ...[
        const SizedBox(width: 8),
        const MutedText('Between two parts:'),
        SegmentedButton<PartJoin>(
          key: const ValueKey('part join'),
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: PartJoin.cut, label: Text('A cut')),
            ButtonSegment(value: PartJoin.fade, label: Text('A fade')),
          ],
          selected: {c.partJoin},
          onSelectionChanged: c.isRunning
              ? null
              : (picked) => c.partJoin = picked.first,
        ),
      ],
      if (!c.partsJoined && c.partList.isNotEmpty)
        const MutedText(
          'One part on this system: several parts as one video are not '
          'written here yet.',
          key: ValueKey('video page one part'),
        ),
    ],
  );

  // A phone on its side (sketch P2 of the design note; spec §10.181):
  // the picture as large as the phone allows, the way back and the
  // parts' sum over its corners, and under it one row to play and step
  // by and the timeline. The buttons of the upright page stand beside
  // the picture (spec §10.213).
  Widget _onItsSide(BuildContext context, double width) {
    return Column(
      key: const ValueKey('video page on its side'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _sidePicture(context)),
              const SizedBox(width: 8),
              // The buttons beside the picture, as upright (owner on
              // the iPhone, 2026-12-17: on its side "no buttons are
              // visible"; spec §10.213).
              SizedBox(
                key: const ValueKey('video page side controls'),
                width: math.min(300, width * 0.38),
                child: SingleChildScrollView(child: _phoneControls()),
              ),
            ],
          ),
        ),
        Row(
          children: [
            _transport(compact: true),
            const SizedBox(width: 8),
            Expanded(child: _timeline(height: videoPageTimelineHeightSide)),
          ],
        ),
      ],
    );
  }

  Widget _sidePicture(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _player(),
              Positioned(
                left: 0,
                top: 0,
                child: IconButton.filledTonal(
                  key: const ValueKey('video page back'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back),
                  tooltip: 'Back to Color',
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      c.partsText,
                      key: const ValueKey('video page parts'),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Following: its steps in the page's place, for the part chosen.
    if (_following case final begun?) {
      return Material(
        color: pageBackground,
        child: SubjectStagePage(stage: begun.stage, onClose: _followed),
      );
    }
    return _page(context);
  }

  Widget _page(BuildContext context) => Focus(
    focusNode: _keys,
    autofocus: true,
    onKeyEvent: _key,
    child: Listener(
      onPointerDown: (_) {
        if (FocusManager.instance.primaryFocus?.context?.widget
            is! EditableText) {
          _keys.requestFocus();
        }
      },
      child: Material(
        color: pageBackground,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) => LayoutBuilder(
                builder: (context, box) {
                  // A wide window: the list of the parts beside the
                  // picture (sketch D1).
                  final listed =
                      widget.desktop && box.maxWidth >= videoPageListFrom;
                  // A phone on its side (sketch P2): for looking.
                  if (!widget.desktop && box.maxWidth > box.maxHeight) {
                    return _onItsSide(context, box.maxWidth);
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _top(context),
                      const SizedBox(height: 8),
                      Expanded(
                        child: listed
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(child: _player()),
                                  const SizedBox(width: 8),
                                  _partList(),
                                ],
                              )
                            : _player(),
                      ),
                      const SizedBox(height: 8),
                      _transport(),
                      const SizedBox(height: 8),
                      _timeline(),
                      const SizedBox(height: 6),
                      // On a phone in a box of one height, which scrolls
                      // when it must: the picture keeps its size
                      // whatever is marked (owner, 2026-12-17; spec
                      // §10.208).
                      if (widget.desktop) ...[
                        _partLine(listed: listed),
                        const SizedBox(height: 6),
                        _buttons(),
                      ] else
                        SizedBox(
                          key: const ValueKey('video page controls'),
                          height: videoPageControlsHeight,
                          child: SingleChildScrollView(child: _phoneControls()),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
