/// The page for one video, opened over the Color page (owner,
/// 2026-12-11 and 2026-12-15; spec §10.167, §10.168, §10.177): the
/// picture, under it one timeline with small pictures of the video and
/// the parts the run keeps as bands, and the buttons that add, split and
/// remove a part at the mark. On a computer it is laid out as the Color
/// page (owner, 2026-12-18: "video should have same layout"; spec
/// §10.224): the picture large, the player and the timeline under it,
/// the tools as tabs beside it (Parts, Follow) and "Done" at the panel's
/// foot. In the Color page itself, as its tab Edit, on a computer (owner,
/// 2026-12-18: "skip the edit window"; spec §10.226): [frame] gives the
/// Color page's top, tabs and foot, and Parts and Follow are one panel.
/// A phone has sketch D2 of `docs/design/video-page.md`. The Color
/// page keeps the colour, the overlays, the output and the run; this
/// page works on the same [ColorController].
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
import 'package:uwmedia_app/pages/color/color_page.dart'
    show desktopFixedFrom, desktopPanelWidth, desktopSideFrom;
import 'package:uwmedia_app/pages/color/subject_stage.dart';
import 'package:uwmedia_app/pages/color/subject_stage_page.dart';
import 'package:uwmedia_app/widgets/player_bar.dart';
import 'package:uwmedia_app/widgets/section_card.dart';
import 'package:uwmedia_app/widgets/video_timeline.dart';

/// The timeline's height on the page: the ruler holds the pictures.
const videoPageTimelineHeight = 96.0;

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
    this.frame,
    super.key,
  });

  /// On a computer, the Color page's own parts around this one when it is
  /// that page's tab Edit (spec §10.226); `null` for a page of its own.
  final VideoPageFrame? frame;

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

/// What the Color page puts around the Video page shown as its tab Edit
/// (spec §10.226): the line over the picture, the tabs and the foot of
/// the panel.
class VideoPageFrame {
  const VideoPageFrame({
    required this.top,
    required this.tabs,
    required this.foot,
  });

  final Widget top;
  final Widget tabs;
  final Widget foot;
}

/// A video's timeline with its zoom (spec §10.181, §10.227): the wheel
/// zooms around the mark, two fingers zoom, a double touch shows the
/// whole video again, and the buttons beside it zoom in and out. The
/// zoom is the controller's, one for the Color page's tabs and the Video
/// page. While two fingers are down, [line] moves neither the mark nor a
/// part's end.
class TimelineZoom extends StatefulWidget {
  const TimelineZoom({
    required this.controller,
    required this.line,
    this.name = 'video page',
    super.key,
  });

  final ColorController controller;

  /// The timeline, given whether two fingers are down.
  final Widget Function(bool Function() pinching) line;

  /// The first words of the keys.
  final String name;

  @override
  State<TimelineZoom> createState() => _TimelineZoomState();
}

class _TimelineZoomState extends State<TimelineZoom> {
  ColorController get c => widget.controller;

  void _zoomBy(double factor) => c.timelineZoom = c.timelineZoom * factor;

  // Where each finger is, and what the zoom and the fingers' distance
  // were when the second came down.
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
      _pinchFrom = c.timelineZoom;
      _pinchSpan = _span();
    }
  }

  void _fingerMoved(PointerMoveEvent event) {
    if (!_fingers.containsKey(event.pointer)) {
      return;
    }
    _fingers[event.pointer] = event.position;
    if (_pinching && _pinchSpan > 8) {
      c.timelineZoom = _pinchFrom * _span() / _pinchSpan;
    }
  }

  void _fingerUp(PointerEvent event) => _fingers.remove(event.pointer);

  @override
  Widget build(BuildContext context) {
    final zoom = c.timelineZoom;
    return Row(
      children: [
        Expanded(
          child: Listener(
            key: ValueKey('${widget.name} timeline touch'),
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
              onDoubleTap: zoom > 1 ? () => c.timelineZoom = 1 : null,
              child: widget.line(() => _pinching),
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
              onPressed: zoom > 1 ? () => _zoomBy(0.5) : null,
            ),
          ],
        ),
      ],
    );
  }
}

/// The tools of a computer's Video page, one shown at a time beside the
/// picture (spec §10.224).
enum VideoTool {
  parts('Parts', Icons.view_timeline_outlined),
  follow('Follow', Icons.center_focus_weak);

  const VideoTool(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _VideoPageState extends State<VideoPage> {
  final _keys = FocusNode(debugLabel: 'the video page');

  // The tab shown on a computer.
  VideoTool _tool = VideoTool.parts;
  List<ui.Image> _pictures = const [];
  bool _gone = false;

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

  // A phone's top: the way back, the name, the parts and "Done".
  Widget _top(BuildContext context) => Row(
    children: [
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
      leading: [
        if (!compact && c.hasPlayLayers)
          Tooltip(
            message: overlaysSwitchTip,
            child: FilterChip(
              key: const ValueKey('video page overlays'),
              label: const Text('Overlays'),
              selected: c.playOverlays,
              onSelected: (on) => c.playOverlays = on,
            ),
          ),
      ],
      trailing: [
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
    final view = c.timelineView;
    return TimelineZoom(
      controller: c,
      line: (pinching) => VideoTimeline(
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
          if (!pinching()) {
            unawaited(c.scrubToSeconds(seconds, dragged: true));
          }
        },
        onPart: c.canTrim
            ? (start, end) {
                if (!pinching()) {
                  c.setPart(start, end);
                }
              }
            : null,
      ),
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

  // -- a computer: the picture large, the tools beside it (spec §10.224) -----

  // The parts, a row each with its times, its length and whether a
  // subject is followed in it; a click chooses the part and shows its
  // start.
  Widget _partRows() {
    final parts = c.partList;
    final chosen = c.partIndex;
    const figures = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    return Column(
      key: const ValueKey('video page list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (parts.isEmpty)
          const MutedText(
            'None: the whole video is written.',
            key: ValueKey('video page list empty'),
          )
        else
          for (final (index, part) in parts.indexed)
            ListTile(
              key: ValueKey('video page row $index'),
              dense: true,
              selected: index == chosen,
              selectedTileColor: Theme.of(context).colorScheme.primary
                  .withValues(alpha: 0.12),
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              leading: Text('${index + 1}', style: figures),
              minLeadingWidth: 16,
              title: Text(
                '${partClock(part.start)} to ${partClock(part.end)}',
                style: figures,
              ),
              subtitle: Text(
                '${(part.end - part.start).toStringAsFixed(1)} s, '
                '${c.partFollowed(index) ? 'a subject is followed' : 'no subject followed'}',
              ),
              onTap: c.isRunning ? null : () => c.choosePart(index),
            ),
      ],
    );
  }

  // The part chosen and its ends set at the mark, or what the whole
  // video being written means.
  Widget _partLine() {
    final index = c.partIndex;
    if (index == null) {
      return const MutedText(
        'The whole video is written. To write only a part of it, put the '
        'mark where the part starts and press "Mark", then where it ends '
        'and press "Mark" again.',
        key: ValueKey('video page whole'),
      );
    }
    final on = !c.isRunning;
    // The part on one line, its two buttons together under it (in one
    // wrap "End here" fell alone onto a line of its own).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Wrap(
          spacing: 10,
          children: [
            Text(
              'Part ${index + 1} of ${c.partList.length}',
              key: const ValueKey('video page part'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(c.partText),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              key: const ValueKey('video page start here'),
              onPressed: on ? c.partStartHere : null,
              child: const Text('Start here'),
            ),
            OutlinedButton(
              key: const ValueKey('video page end here'),
              onPressed: on ? c.partEndHere : null,
              child: const Text('End here'),
            ),
          ],
        ),
      ],
    );
  }

  // The controls of a tab.
  List<Widget> _panel(VideoTool tool) {
    switch (tool) {
      case VideoTool.parts:
        return [
          _partLine(),
          _buttons(),
          ?_join(),
          const Divider(),
          const Text(
            'Parts',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          _partRows(),
        ];
      case VideoTool.follow:
        final index = c.partIndex;
        final followed = index != null ? c.partFollowed(index) : c.hasSubject;
        return [
          const MutedText(
            'The picture keeps a subject in view: the window kept moves '
            'with it through the part chosen, or through the whole video '
            'where no part is chosen.',
          ),
          Text(
            index == null
                ? 'The whole video'
                : 'Part ${index + 1} of ${c.partList.length}, ${c.partText}',
            key: const ValueKey('video page follow part'),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          MutedText(
            followed ? 'A subject is followed.' : 'No subject followed.',
            key: const ValueKey('video page followed'),
          ),
          if (c.canFollowSubject)
            _followButton()
          else
            const MutedText(
              'Following needs one video chosen, and no run going.',
            ),
        ];
    }
  }

  // The Color page's tab Edit (spec §10.226): the parts, following a
  // subject under them, and what is written played; Save is the Color
  // page's, at the foot.
  List<Widget> _editPanel() => [
    // What the parts come to, as the page of its own says over the
    // picture.
    MutedText(c.partsText, key: const ValueKey('video page parts')),
    ..._panel(VideoTool.parts),
    const Divider(),
    const Text(
      'Follow a subject',
      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
    ),
    ..._panel(VideoTool.follow),
    const Divider(),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: Tooltip(
        message: _playWrittenTip,
        child: OutlinedButton.icon(
          key: const ValueKey('play written'),
          onPressed: c.canPlay && !c.playing ? c.playWritten : null,
          icon: const Icon(Icons.play_arrow, size: 18),
          label: const Text('Play the result'),
        ),
      ),
    ),
  ];

  // The tabs, one chosen.
  Widget _tabs() => Material(
    color: cardBackground,
    child: Row(
      children: [
        for (final t in VideoTool.values)
          Expanded(
            child: InkWell(
              key: ValueKey('video tool ${t.name}'),
              onTap: () => setState(() => _tool = t),
              child: Container(
                height: 64,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: t == _tool ? accent : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 2,
                  children: [
                    Icon(
                      t.icon,
                      size: 22,
                      color: t == _tool ? accent : mutedText,
                    ),
                    Text(
                      t.label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: t == _tool ? accent : mutedText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );

  // The panel's foot: what is written played, and back to Color.
  Widget _foot(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Tooltip(
          message: _playWrittenTip,
          child: OutlinedButton.icon(
            key: const ValueKey('play written'),
            onPressed: c.canPlay && !c.playing ? c.playWritten : null,
            icon: const Icon(Icons.play_arrow, size: 18),
            label: const Text('Play the result'),
          ),
        ),
        SizedBox(
          height: 44,
          child: FilledButton(
            key: const ValueKey('video page done'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ),
      ],
    ),
  );

  // The picture side: the way back, the video's name and its parts, the
  // picture, the player and the timeline. [fixed]: the picture takes the
  // height the rest leaves; otherwise it has a height of its own.
  Widget _desktopPicture(BuildContext context, {required bool fixed}) {
    final top =
        widget.frame?.top ??
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
          child: Row(
            spacing: 8,
            children: [
              TextButton.icon(
                key: const ValueKey('video page back'),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back, size: 18),
                label: const Text('Color'),
              ),
              Expanded(
                child: Text(
                  c.videoName ?? '',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              Flexible(
                child: MutedText(
                  c.partsText,
                  key: const ValueKey('video page parts'),
                  maxLines: 1,
                ),
              ),
            ],
          ),
        );
    final under = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [_transport(), _timeline()],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        top,
        if (fixed)
          Expanded(child: _player())
        else
          SizedBox(height: 360, child: _player()),
        under,
      ],
    );
  }

  // A computer's page (owner, 2026-12-18: "video should have same
  // layout"): as the Color page's (spec §10.223), the same tabs at every
  // size of the window.
  Widget _desktop(BuildContext context, BoxConstraints page) {
    final frame = widget.frame;
    final panel = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: frame == null ? _panel(_tool) : _editPanel(),
      ),
    );
    final tabs = frame?.tabs ?? _tabs();
    final foot = frame?.foot ?? _foot(context);
    // Narrower than a computer's smallest window: one column that
    // scrolls, the picture over the tools.
    if (page.maxWidth < desktopSideFrom) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [_desktopPicture(context, fixed: false), tabs, panel, foot],
        ),
      );
    }
    final fixed = page.maxHeight >= desktopFixedFrom;
    final picture = _desktopPicture(context, fixed: fixed);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          // Lower than that, the picture side scrolls.
          child: fixed ? picture : SingleChildScrollView(child: picture),
        ),
        const VerticalDivider(width: 1),
        SizedBox(
          key: const ValueKey('video page panel'),
          width: math.min(desktopPanelWidth, page.maxWidth * 0.4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tabs,
              Expanded(child: SingleChildScrollView(child: panel)),
              const Divider(height: 1),
              foot,
            ],
          ),
        ),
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
    ],
  );

  // How the parts are joined, on a line of its own: a cut or a fade
  // where there are two or more, or that this system writes one part.
  Widget? _join() {
    if (c.partList.length > 1 && c.partsFaded) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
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
      );
    }
    if (!c.partsJoined && c.partList.isNotEmpty) {
      return const MutedText(
        'One part on this system: several parts as one video are not '
        'written here yet.',
        key: ValueKey('video page one part'),
      );
    }
    return null;
  }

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
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) => LayoutBuilder(
              builder: (context, box) {
                if (widget.desktop) {
                  return _desktop(context, box);
                }
                // A phone on its side (sketch P2): for looking.
                if (box.maxWidth > box.maxHeight) {
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: _onItsSide(context, box.maxWidth - 24),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _top(context),
                      const SizedBox(height: 8),
                      Expanded(child: _player()),
                      const SizedBox(height: 8),
                      _transport(),
                      const SizedBox(height: 8),
                      _timeline(),
                      const SizedBox(height: 6),
                      // In a box of one height, which scrolls when it
                      // must: the picture keeps its size whatever is
                      // marked (owner, 2026-12-17; spec §10.208).
                      SizedBox(
                        key: const ValueKey('video page controls'),
                        height: videoPageControlsHeight,
                        child: SingleChildScrollView(child: _phoneControls()),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}
