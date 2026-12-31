/// The subject stage as it is shown (spec §10.120, §10.121, §10.124): the
/// video over the whole Color page, and a guided flow of four steps
/// beside it on a wide window or under it on a phone (the shape, the
/// subject, the check, the result). Behind it the fine-tuning by hand:
/// the player's full controls, a timeline and the keyframes.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/crop/subject_follow.dart';
import 'package:uwmedia_app/core/engine/share_sizes.dart';
import 'package:uwmedia_app/pages/color/subject_stage.dart';
import 'package:uwmedia_app/pages/shared/loading_icon.dart';
import 'package:uwmedia_app/widgets/section_card.dart';
import 'package:uwmedia_app/widgets/video_timeline.dart';

/// The width from which the steps stand beside the picture.
const subjectStageWide = 900.0;

const _subjectColor = Color(0xFFFFD54F);
const _handColor = Color(0xFFECECEC);
const _partColor = Color(0xFFE0B341);
const _doubtColor = Color(0xFFF2994A);

/// The window's shapes as the stage names them.
const subjectShapeLabels = {
  ShareShape.asShot: 'As shot',
  ShareShape.portraitCropped: 'Portrait 9:16',
  ShareShape.landscapeCropped: 'Landscape 16:9',
  ShareShape.squareCropped: 'Square 1:1',
};

/// A time in a video as minutes, seconds and the frame of that second
/// ("0:12.08").
String stageTime(double seconds, double fps) {
  final rate = fps <= 0 ? 30.0 : fps;
  // The frame the time is in; a time a hair under a frame's start is that
  // frame.
  final frame = (seconds * rate + 1e-6).floor();
  final perSecond = rate.round().clamp(1, 1000);
  final whole = frame ~/ perSecond;
  final rest = (frame % perSecond).toString().padLeft(2, '0');
  final secs = (whole % 60).toString().padLeft(2, '0');
  return '${whole ~/ 60}:$secs.$rest';
}

/// What a drag on the picture does.
enum SubjectTool { subject, window }

class SubjectStagePage extends StatefulWidget {
  const SubjectStagePage({required this.stage, this.onClose, super.key});

  final SubjectStage stage;

  /// Where the stage is part of another page (the Video page, spec
  /// §10.171): told when it is done, with whether what was made is kept.
  /// Without it the stage is a page of its own and closes itself.
  final void Function(bool keep)? onClose;

  @override
  State<SubjectStagePage> createState() => _SubjectStagePageState();
}

class _SubjectStagePageState extends State<SubjectStagePage> {
  // Where a box being dragged started, in fractions of the picture.
  Offset? _from;

  // The window's middle when a drag began.
  Offset? _windowFrom;
  SubjectTool _tool = SubjectTool.subject;

  // The tab shown on a phone.
  int _tab = 0;

  // The guided flow (spec §10.124): the step shown, 0 to 3, and whether
  // the page shows the fine-tuning by hand in its place.
  int _step = 0;
  bool _fine = false;

  SubjectStage get stage => widget.stage;

  // The picture drawn: the page's own hold on the stage's, so that it is
  // still there while the page closes (the stage ends with "Done", the
  // page is drawn until it has faded: the picture it then drew was one
  // thrown away, an error a frame in the log; owner's report, 2026-12-02).
  ui.Image? _shownOf;
  ui.Image? _shown;

  void _hold() {
    final image = stage.image;
    // The stage's last picture stays when the stage has ended.
    if (image == null || identical(image, _shownOf)) {
      return;
    }
    _shown?.dispose();
    _shownOf = image;
    _shown = image.clone();
  }

  @override
  void dispose() {
    stage.removeListener(_hold);
    _shown?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    stage.addListener(_hold);
    _hold();
    // Where nothing follows a subject, there is no subject to draw: the
    // window is placed by hand (owner on Windows, 2026-12-18; spec
    // §10.222).
    if (!_follows) {
      _tool = SubjectTool.window;
      _tab = 1;
    }
    // The frame the preview stands at, at the stage's size.
    stage.seek(stage.position);
    // Opened again: where the work was left.
    if (!stage.followed.isEmpty) {
      // What was followed is from the box the stage comes with.
      _followedBox = stage.box;
      _step = 2;
    } else if (stage.track.isNotEmpty) {
      // Placed by hand: the step that does it where nothing follows,
      // the fine-tuning where the guide has no such step.
      if (stage.tracker == null) {
        _step = 1;
      } else {
        _fine = true;
      }
    }
  }

  void _go(int step) {
    if (stage.playing) {
      stage.pause();
    }
    // The last step shows what is written: the window's part alone.
    stage.setAsCropped(step == 3 && stage.window != null);
    setState(() {
      _step = step.clamp(0, 3);
      _fine = false;
    });
  }

  // The way to every control (owner on the Mac, 2026-12-26: it "has a
  // lot more of functionality than key frames", then: "change button
  // text to Advanced").
  static const _fineLabel = 'Advanced';

  void _byHand() {
    stage.setAsCropped(false);
    setState(() {
      _fine = true;
      // Placing by hand is what one comes for: a touch on the picture
      // places the window, and the keyframes are what is shown.
      _tool = SubjectTool.window;
      _tab = 2;
    });
  }

  // -- the picture -----------------------------------------------------------

  // [tool] says what a finger on the picture does: it draws the subject's
  // box, or it puts the window's middle where it is (with [keyframe] as a
  // keyframe at this time, the fine-tuning by hand). With [correction]
  // a keyframe it sets puts right what was followed (the guide's steps),
  // and goes when the subject is followed again there (spec §10.155).
  Widget _picture(
    BoxConstraints constraints,
    SubjectTool tool, {
    bool keyframe = false,
    bool correction = false,
  }) {
    final window = stage.window;
    final cut = stage.asCropped && window != null;
    // The whole picture, or the window's part of it, as large as the room
    // allows.
    final shape = cut
        ? (window.width * stage.width) / (window.height * stage.height)
        : stage.width / stage.height;
    var width = constraints.maxWidth;
    var height = width / shape;
    if (height > constraints.maxHeight) {
      height = constraints.maxHeight;
      width = height * shape;
    }
    Offset fraction(Offset local) => Offset(
      (local.dx / width).clamp(0.0, 1.0),
      (local.dy / height).clamp(0.0, 1.0),
    );
    final image = _shown;
    return Center(
      child: SizedBox(
        key: const ValueKey('subject picture'),
        width: width,
        height: height,
        child: GestureDetector(
          // A drag counts from where the finger came down, not from where
          // it had moved far enough to be a drag.
          dragStartBehavior: DragStartBehavior.down,
          // The subject is chosen and the window moved on the whole
          // picture, standing still.
          // A tap on the subject puts the window's middle there (on the
          // finger's lifting, so that a drag never jumps the window under
          // the finger first).
          onTapUp: cut || tool != SubjectTool.window
              ? null
              : (d) {
                  if (stage.playing) {
                    stage.pause();
                  }
                  final at = fraction(d.localPosition);
                  stage.centreWindowOn(
                    at.dx,
                    at.dy,
                    keyframe: keyframe,
                    correction: correction,
                  );
                },
          onPanStart: cut
              ? null
              : (d) {
                  if (stage.playing) {
                    stage.pause();
                  }
                  _from = fraction(d.localPosition);
                  // A drag moves the window by as much as the finger moves,
                  // wherever it starts (its frame, inside it or beside it),
                  // so the subject stays in sight (owner, 2026-11-30).
                  _windowFrom = stage.window?.center;
                },
          onPanUpdate: cut
              ? null
              : (d) {
                  final from = _from;
                  if (from == null) {
                    return;
                  }
                  if (tool == SubjectTool.subject) {
                    stage.setBox(
                      Rect.fromPoints(from, fraction(d.localPosition)),
                    );
                  } else {
                    final start = _windowFrom ?? from;
                    final at = start + (fraction(d.localPosition) - from);
                    stage.centreWindowOn(
                      at.dx.clamp(0.0, 1.0),
                      at.dy.clamp(0.0, 1.0),
                      keyframe: keyframe,
                      correction: correction,
                    );
                  }
                },
          onPanEnd: cut
              ? null
              : (_) {
                  _from = null;
                  _windowFrom = null;
                },
          child: ColoredBox(
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (image != null)
                  CustomPaint(
                    painter: _PicturePainter(
                      image: image,
                      window: window,
                      cut: cut,
                      // The subject's box where it was drawn; at another
                      // time the subject is somewhere else.
                      box:
                          tool == SubjectTool.subject ||
                              ((stage.boxAt ?? -1) - stage.position).abs() <
                                  0.05
                          ? stage.box
                          : null,
                      middle: tool == SubjectTool.window,
                      path: [
                        for (final k in stage.track.keyframes)
                          stage.windowAt(k.seconds)?.center,
                      ].nonNulls.toList(),
                    ),
                  ),
                if (stage.loading && image == null)
                  const Center(child: LoadingIcon()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // -- the player's controls -----------------------------------------------

  Widget _toggle(String key, String label, bool on, ValueChanged<bool> set) =>
      FilterChip(
        key: ValueKey(key),
        label: Text(label),
        selected: on,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        onSelected: set,
      );

  static String _speedText(double s) =>
      s == s.roundToDouble() ? s.toStringAsFixed(0) : '$s';

  Widget _transport({required bool wide}) {
    final at = stage.position.clamp(0.0, stage.seconds);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            IconButton(
              key: const ValueKey('subject back'),
              tooltip: 'One frame back',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => stage.step(-1),
            ),
            IconButton.filled(
              key: const ValueKey('subject play'),
              tooltip: stage.playing ? 'Pause' : 'Play',
              iconSize: wide ? 24 : 28,
              icon: Icon(stage.playing ? Icons.pause : Icons.play_arrow),
              onPressed: stage.playing ? stage.pause : stage.play,
            ),
            IconButton(
              key: const ValueKey('subject on'),
              tooltip: 'One frame on',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => stage.step(1),
            ),
            const SizedBox(width: 4),
            Text.rich(
              TextSpan(
                text: stageTime(at, stage.fps),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                children: [
                  TextSpan(
                    text: ' / ${stageTime(stage.seconds, stage.fps)}',
                    style: const TextStyle(
                      color: mutedText,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
              key: const ValueKey('subject clock'),
            ),
          ],
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          runSpacing: 4,
          children: [
            PopupMenuButton<double>(
              key: const ValueKey('subject speed'),
              tooltip: 'How fast it plays',
              initialValue: stage.speed,
              onSelected: stage.setSpeed,
              itemBuilder: (_) => [
                for (final s in const [0.5, 1.0, 2.0])
                  PopupMenuItem(value: s, child: Text('${_speedText(s)}×')),
              ],
              child: Chip(
                label: Text('${_speedText(stage.speed)}×'),
                visualDensity: VisualDensity.compact,
              ),
            ),
            _toggle(
              'subject cropped',
              'As cropped',
              stage.asCropped,
              stage.setAsCropped,
            ),
            _toggle(
              'subject original',
              'Original',
              stage.original,
              stage.setOriginal,
            ),
          ],
        ),
      ],
    );
  }

  // -- the timeline ------------------------------------------------------------

  // The video's length to go along (spec §10.126): the part the run
  // keeps (set on the Color page, shown here), the stretch the subject
  // was followed over and its doubtful parts, where the subject was
  // chosen, and with [keyframes] the window's keyframes.
  Widget _line({required bool keyframes}) => VideoTimeline(
    key: const ValueKey('subject time'),
    seconds: stage.seconds,
    position: stage.position.clamp(0.0, stage.seconds),
    onSeek: stage.seek,
    partStart: stage.partStart > 0 || stage.partEnd < stage.seconds
        ? stage.partStart
        : null,
    partEnd: stage.partStart > 0 || stage.partEnd < stage.seconds
        ? stage.partEnd
        : null,
    stretches: [
      if (!stage.followed.isEmpty)
        (
          start: stage.followed.start,
          end: stage.followed.end,
          color: _subjectColor,
        ),
      for (final (from, to) in stage.followed.doubtful)
        (start: from, end: to, color: _doubtColor),
    ],
    marks: [
      if (stage.boxAt != null)
        (seconds: stage.boxAt!, color: _subjectColor, diamond: false),
      if (keyframes)
        for (final k in stage.track.keyframes)
          (
            seconds: k.seconds,
            color: k.byHand ? _handColor : accent,
            diamond: true,
          ),
    ],
  );

  Widget _timeline() {
    Widget mark(Widget sign, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [sign, MutedText(label, size: 11)],
    );
    Widget diamond(Color color) => Transform.rotate(
      angle: 0.785398,
      child: SizedBox.square(dimension: 8, child: ColoredBox(color: color)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        _line(keyframes: true),
        Wrap(
          spacing: 16,
          runSpacing: 2,
          children: [
            mark(diamond(_handColor), 'Keyframe set by hand'),
            mark(diamond(accent), 'Keyframe from following'),
            mark(
              const SizedBox(
                width: 12,
                height: 5,
                child: ColoredBox(color: _subjectColor),
              ),
              'Followed',
            ),
            mark(
              const SizedBox(
                width: 12,
                height: 5,
                child: ColoredBox(color: _doubtColor),
              ),
              'Doubtful',
            ),
            mark(
              const SizedBox(
                width: 12,
                height: 8,
                child: ColoredBox(color: _partColor),
              ),
              'Part the run keeps',
            ),
          ],
        ),
      ],
    );
  }

  // -- the three steps -------------------------------------------------------

  Widget _heading(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: mutedText,
      letterSpacing: 0.5,
    ),
  );

  Widget _toolChoice() => SegmentedButton<SubjectTool>(
    key: const ValueKey('subject tool'),
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(value: SubjectTool.subject, label: Text('Draw subject')),
      ButtonSegment(value: SubjectTool.window, label: Text('Place window')),
    ],
    selected: {_tool},
    onSelectionChanged: (picked) => setState(() => _tool = picked.first),
  );

  String _subjectStatus() {
    final followed = stage.followed;
    if (stage.box == null && followed.isEmpty) {
      return 'No subject chosen.';
    }
    if (followed.isEmpty) {
      final at = stageTime(stage.boxAt ?? 0, stage.fps);
      return stage.tracker == null
          ? 'Subject chosen at $at. Move the window to it with keyframes.'
          : 'Subject chosen at $at.';
    }
    final lost = followed.lostAt;
    final doubts = followed.doubtful.length;
    return [
      'Followed ${stageTime(followed.start, stage.fps)} to '
          '${stageTime(followed.end, stage.fps)}.',
      if (lost != null) 'The tracker lost it at ${stageTime(lost, stage.fps)}.',
      if (doubts == 0)
        'Nothing to doubt.'
      else
        '$doubts doubtful ${doubts == 1 ? 'part' : 'parts'}: it may be on '
            'something else there.',
    ].join(' ');
  }

  Widget _subjectStep({required bool withTool}) {
    final chosen = stage.box != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const Text(
          'Drag a box around the subject on the picture, then follow it.',
        ),
        if (withTool) _toolChoice(),
        if (stage.following)
          Row(
            spacing: 8,
            children: [
              SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: stage.followProgress,
                ),
              ),
              Expanded(child: Text(followingText(stage.followProgress))),
              OutlinedButton(
                key: const ValueKey('subject stop follow'),
                onPressed: stage.stopFollowing,
                child: const Text('Stop'),
              ),
            ],
          )
        else
          Tooltip(
            message: stage.tracker == null
                ? 'Move the window to the subject with keyframes'
                : chosen
                ? stage.window == null
                      ? 'Choose a shape or a smaller size first: the whole '
                            'picture is kept'
                      : 'Follows the subject from where its box was drawn: '
                            'back to the start, or on to the end'
                : 'Drag a box around the subject first',
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  key: const ValueKey('subject follow back'),
                  onPressed: stage.canFollow
                      ? () => stage.follow(way: FollowWay.backward)
                      : null,
                  child: const Text('Follow backward'),
                ),
                FilledButton(
                  key: const ValueKey('subject follow'),
                  onPressed: stage.canFollow ? stage.follow : null,
                  child: const Text('Follow forward'),
                ),
              ],
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: pageBackground,
            border: Border.all(color: cardBorder),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(_subjectStatus(), key: const ValueKey('subject status')),
                if (stage.followError != null)
                  Text(
                    stage.followError!,
                    style: const TextStyle(color: _doubtColor),
                  ),
                for (final (i, (from, to)) in stage.followed.doubtful.indexed)
                  InkWell(
                    key: ValueKey('subject doubt $i'),
                    onTap: () => stage.seek(from),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        'Look at ${stageTime(from, stage.fps)} to '
                        '${stageTime(to, stage.fps)}',
                        style: const TextStyle(
                          color: _doubtColor,
                          decoration: TextDecoration.underline,
                          decorationColor: _doubtColor,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: OutlinedButton(
                key: const ValueKey('subject centre'),
                onPressed: chosen && stage.window != null
                    ? stage.centreOnSubject
                    : null,
                child: const Text('Centre window on it'),
              ),
            ),
            OutlinedButton(
              key: const ValueKey('subject clear'),
              onPressed: chosen ? () => stage.setBox(null) : null,
              child: const Text('Clear'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _labelled(String label, Widget control) => Row(
    spacing: 8,
    children: [
      SizedBox(width: 84, child: Text(label)),
      Expanded(child: control),
    ],
  );

  Widget _windowStep() {
    final zoom = 1 / stage.windowSize;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        _labelled(
          'Shape',
          DropdownButton<ShareShape>(
            key: const ValueKey('subject shape'),
            value: stage.shape,
            isExpanded: true,
            isDense: true,
            items: [
              for (final shape in stage.shapes)
                DropdownMenuItem(
                  value: shape,
                  child: Text(subjectShapeLabels[shape] ?? shape.name),
                ),
            ],
            onChanged: (picked) {
              if (picked != null) {
                stage.setShape(picked);
              }
            },
          ),
        ),
        _labelled(
          'Size',
          Row(
            children: [
              Expanded(
                child: Slider(
                  key: const ValueKey('subject size'),
                  min: 1,
                  max: 1 / minCropSize,
                  value: zoom.clamp(1, 1 / minCropSize),
                  onChanged: (v) => stage.setWindowSize(1 / v),
                ),
              ),
              SizedBox(width: 36, child: Text('${zoom.toStringAsFixed(1)}×')),
            ],
          ),
        ),
        _labelled(
          'Smoothness',
          Row(
            children: [
              Expanded(
                child: Slider(
                  key: const ValueKey('subject smoothness'),
                  value: stage.smoothness,
                  onChanged: stage.setSmoothness,
                ),
              ),
              const SizedBox(width: 36),
            ],
          ),
        ),
        MutedText(
          stage.window == null
              ? 'The whole picture is kept: choose a shape or a smaller '
                    'size to have a window that can move.'
              : 'The window keeps one shape and size through the video. To '
                    'place it, touch the subject on the picture: the '
                    'window\'s middle goes there.',
          size: 11,
        ),
      ],
    );
  }

  Widget _keyframesStep() {
    final keys = stage.track.keyframes;
    final here = stage.track.indexAt(stage.position);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: MutedText(
                keys.isEmpty
                    ? 'None: the window stands still. Go to a time and '
                          'touch the subject on the picture: the window\'s '
                          'middle goes there, and that is a keyframe.'
                    : '${keys.length} set. The window moves from one to '
                          'the next. Touch the subject at another time for '
                          'one more.',
                size: 11,
              ),
            ),
            OutlinedButton(
              key: const ValueKey('subject add key'),
              onPressed: stage.window == null ? null : stage.addKeyframe,
              child: const Text('Add here'),
            ),
          ],
        ),
        if (keys.isNotEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: cardBorder),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              children: [
                for (var i = 0; i < keys.length; i++)
                  InkWell(
                    key: ValueKey('subject key $i'),
                    onTap: () => stage.seek(keys[i].seconds),
                    child: ColoredBox(
                      color: i == here
                          ? const Color(0xFF2F3A40)
                          : Colors.transparent,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Row(
                          spacing: 8,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 8,
                              color: keys[i].byHand ? _handColor : accent,
                            ),
                            Text(stageTime(keys[i].seconds, stage.fps)),
                            Expanded(
                              child: MutedText(
                                keys[i].byHand ? 'by hand' : 'followed',
                                size: 11,
                              ),
                            ),
                            IconButton(
                              key: ValueKey('subject key $i remove'),
                              tooltip: 'Remove this keyframe',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () => stage.removeKeyframe(i),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        OutlinedButton(
          key: const ValueKey('subject clear keys'),
          onPressed: keys.isEmpty ? null : stage.clearKeyframes,
          child: const Text('Clear all'),
        ),
      ],
    );
  }

  // -- the guided flow (spec §10.124) -----------------------------------------

  // Whether the subject can be followed here; where it cannot (spec
  // §10.123 (a)) the second step places the window and the check of what
  // was followed is left out (spec §10.152).
  bool get _follows => stage.tracker != null;

  // The steps there are, and the one shown among them.
  int get _steps => _follows ? 4 : 3;
  int get _stepShown => _follows || _step < 2 ? _step : _step - 1;

  // What a drag on the picture does at the step shown: it moves the
  // window, but for the step that marks the subject.
  SubjectTool get _stepTool =>
      _step == 1 && _follows ? SubjectTool.subject : SubjectTool.window;

  // The step that places the window by hand: each placing is a keyframe
  // at the time shown.
  bool get _placing => _step == 1 && !_follows;

  String get _followedRange =>
      '${stageTime(stage.followed.start, stage.fps)} to '
      '${stageTime(stage.followed.end, stage.fps)}';

  (String, String) get _stepText {
    final doubts = stage.followed.doubtful.length;
    return switch (_step) {
      0 => (
        'Choose the shape of the video',
        'The blue window is what will be kept. Touch the picture where '
            'its middle should be; it will move with the subject.',
      ),
      1 =>
        stage.tracker == null
            ? (
                'Place the window',
                'Go to a time, then drag the window onto the subject. Do '
                    'the same at later times: the window moves from one '
                    'place to the next.',
              )
            : (
                'Mark the subject',
                'Go to where it is clearly seen, then drag a box around it '
                    'on the picture.',
              ),
      2 =>
        stage.followed.isEmpty
            ? (
                'Nothing followed yet',
                'Go back to mark the subject, or place the window by hand.',
              )
            : doubts == 0
            ? (
                'Followed, nothing looks wrong',
                'Followed $_followedRange. Play it to see for yourself.',
              )
            : (
                'Check where it may be wrong',
                'Followed $_followedRange. In $doubts '
                    '${doubts == 1 ? 'place' : 'places'} the window may be '
                    'on something else. If it is, touch the subject on the '
                    'picture: the window\'s middle goes there.',
              ),
      _ => (
        'This is what will be written',
        stage.window == null
            ? 'The whole picture is kept. Play it to see it with the colour '
                  'correction on.'
            : 'Play it to see the video as cropped, with the colour '
                  'correction on.',
      ),
    };
  }

  Widget _progress() => Row(
    spacing: 6,
    children: [
      for (var i = 0; i < _steps; i++)
        Expanded(
          child: SizedBox(
            height: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: i <= _stepShown ? accent : const Color(0xFF3A3A3A),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _stepHead(BuildContext context) {
    final (title, text) = _stepText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        _progress(),
        const SizedBox(height: 2),
        Text(
          title,
          key: const ValueKey('guided title'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(text, key: const ValueKey('guided text')),
      ],
    );
  }

  // Play, the video's length to go along, and the time.
  Widget _scrub() => Row(
    spacing: 8,
    children: [
      IconButton.filled(
        key: const ValueKey('subject play'),
        tooltip: stage.playing ? 'Pause' : 'Play',
        iconSize: 26,
        icon: Icon(stage.playing ? Icons.pause : Icons.play_arrow),
        onPressed: stage.playing ? stage.pause : stage.play,
      ),
      // Where the window is placed by hand, the places set are on the line.
      Expanded(child: _line(keyframes: _placing)),
      Text(
        stageTime(stage.position.clamp(0.0, stage.seconds), stage.fps),
        key: const ValueKey('subject clock'),
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      ),
    ],
  );

  Widget _shapeStep() {
    final zoom = 1 / stage.windowSize;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 2.8,
          children: [
            for (final shape in stage.shapes)
              OutlinedButton(
                key: ValueKey('guided shape ${shape.name}'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: shape == stage.shape
                      ? const Color(0xFF10384A)
                      : cardBackground,
                  side: BorderSide(
                    color: shape == stage.shape ? accent : cardBorder,
                    width: shape == stage.shape ? 2 : 1,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () {
                  stage.setShape(shape);
                  // As shot there is a window only when zoomed in.
                  if (shape == ShareShape.asShot && stage.windowSize >= 1) {
                    stage.setWindowSize(0.7);
                  }
                },
                child: Text(
                  shape == ShareShape.asShot
                      ? 'As shot, zoomed in'
                      : subjectShapeLabels[shape] ?? shape.name,
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
        Row(
          spacing: 8,
          children: [
            const Text('Zoom'),
            Expanded(
              child: Slider(
                key: const ValueKey('subject size'),
                min: 1,
                max: 1 / minCropSize,
                value: zoom.clamp(1, 1 / minCropSize),
                onChanged: (v) => stage.setWindowSize(1 / v),
              ),
            ),
            SizedBox(width: 36, child: Text('${zoom.toStringAsFixed(1)}×')),
          ],
        ),
        if (stage.window == null)
          const MutedText(
            'The whole picture is kept as it is: choose another shape, or '
            'zoom in, to have a window that can follow the subject.',
            size: 12,
          ),
      ],
    );
  }

  Future<void> _followIt() async {
    // Both ways from the box: the subject may be there before it too.
    await stage.follow(way: FollowWay.both);
    if (mounted && stage.followError == null && !stage.followed.isEmpty) {
      _followedBox = stage.box;
      _go(2);
    }
  }

  // The box the subject was followed from. While it is the one marked,
  // the step's way on is "Next" and the following is not asked for again
  // (owner, 2026-12-11: back and forth asked to follow each time).
  ui.Rect? _followedBox;

  bool get _followedAsMarked =>
      !stage.followed.isEmpty && stage.box != null && stage.box == _followedBox;

  Widget _markStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      if (stage.tracker != null)
        DecoratedBox(
          decoration: BoxDecoration(
            color: cardBackground,
            border: Border.all(color: cardBorder),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Padding(
            padding: EdgeInsets.all(10),
            child: Text(
              'A large, clear subject such as a diver is followed well. A '
              'small fish among others like it is easily lost; the window '
              'can then be placed by hand.',
            ),
          ),
        ),
      if (stage.followError != null)
        Text(stage.followError!, style: const TextStyle(color: _doubtColor)),
      if (stage.tracker != null)
        OutlinedButton(
          key: const ValueKey('guided by hand'),
          onPressed: stage.following ? null : _byHand,
          child: const Text('Place the window by hand instead'),
        )
      else ...[
        Text(switch (stage.track.keyframes.length) {
          0 => 'No place set yet: the window stands still.',
          1 => '1 place set.',
          final n => '$n places set.',
        }, key: const ValueKey('guided places')),
        OutlinedButton(
          key: const ValueKey('guided fine'),
          onPressed: _byHand,
          child: const Text(_fineLabel),
        ),
      ],
    ],
  );

  static String _doubtText(FollowDoubt doubt) => switch (doubt) {
    FollowDoubt.lost => 'The tracker lost it',
    FollowDoubt.jumped => 'It jumped',
    FollowDoubt.resized => 'The box suddenly changed size',
    FollowDoubt.unsure => 'The tracker was unsure',
  };

  Widget _checkStep() {
    final followed = stage.followed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final (i, stretch) in followed.doubtful.indexed)
          DecoratedBox(
            decoration: BoxDecoration(
              color: stage.isRight(i)
                  ? cardBackground
                  : const Color(0xFF3A2A16),
              border: Border.all(
                color: stage.isRight(i) ? cardBorder : _doubtColor,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: ValueKey('guided doubt $i'),
                    onTap: () => stage.seek(stretch.$1),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${stageTime(stretch.$1, stage.fps)} to '
                            '${stageTime(stretch.$2, stage.fps)}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          MutedText(
                            _doubtText(
                              followDoubtOf(
                                followed.boxes,
                                stretch,
                                lostAt: followed.lostAt,
                              ),
                            ),
                            size: 12,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    key: ValueKey('guided right $i'),
                    label: const Text('Looks right'),
                    selected: stage.isRight(i),
                    onSelected: (on) => stage.setRight(i, right: on),
                  ),
                ),
              ],
            ),
          ),
        // How calm the window's way is (spec §10.268), where the result
        // is looked at: the followed keyframes are made again as it moves.
        if (!followed.isEmpty && stage.window != null) ...[
          _labelled(
            'Smoothness',
            Slider(
              key: const ValueKey('guided smoothness'),
              value: stage.smoothness,
              onChanged: stage.setSmoothness,
            ),
          ),
          const MutedText(
            'To the right the window moves more calmly; to the left it '
            'keeps closer to the subject.',
            size: 12,
          ),
        ],
        if (!followed.isEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('guided again'),
              onPressed: () {
                stage.setBox(null);
                _go(1);
              },
              child: const Text('Mark the subject again from here'),
            ),
          ),
      ],
    );
  }

  String get _summary {
    final followed = stage.followed;
    final byHand = stage.track.keyframes.where((k) => k.byHand).length;
    return [
      if (stage.window == null)
        'The whole picture'
      else
        stage.shape == ShareShape.asShot
            ? 'As shot, zoomed in ${(1 / stage.windowSize).toStringAsFixed(1)}×'
            : subjectShapeLabels[stage.shape] ?? stage.shape.name,
      if (!followed.isEmpty)
        'Followed $_followedRange'
      else if (stage.track.isEmpty)
        'The window stands still'
      else
        'The window placed by hand',
      if (followed.doubtful.isNotEmpty)
        '${stage.right.length} of ${followed.doubtful.length} doubtful '
            '${followed.doubtful.length == 1 ? 'place' : 'places'} found '
            'right',
      if (byHand > 0) '$byHand ${byHand == 1 ? 'place' : 'places'} set by hand',
    ].join('\n');
  }

  Widget _readyStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          color: cardBackground,
          border: Border.all(color: cardBorder),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Text(_summary, key: const ValueKey('guided summary')),
        ),
      ),
      OutlinedButton(
        key: const ValueKey('guided fine'),
        onPressed: _byHand,
        child: const Text(_fineLabel),
      ),
    ],
  );

  Widget _stepBody() => switch (_step) {
    0 => _shapeStep(),
    1 => _markStep(),
    2 => _checkStep(),
    _ => _readyStep(),
  };

  // Back, and the step's one way on.
  Widget _stepButtons(BuildContext context) {
    final Widget onward;
    if (_step == 1 && stage.following) {
      onward = Row(
        spacing: 8,
        children: [
          SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: stage.followProgress,
            ),
          ),
          Expanded(child: Text(followingText(stage.followProgress))),
          OutlinedButton(
            key: const ValueKey('subject stop follow'),
            onPressed: stage.stopFollowing,
            child: const Text('Stop'),
          ),
        ],
      );
    } else {
      final (label, action) = switch (_step) {
        0 => (
          _follows ? 'Next: mark the subject' : 'Next: place the window',
          stage.window == null ? null : () => _go(1),
        ),
        1 =>
          _follows
              ? _followedAsMarked
                    ? ('Next', () => _go(2))
                    : ('Follow it', stage.canFollow ? _followIt : null)
              // Nothing followed to check: on to what is written.
              : ('Next', () => _go(3)),
        2 => ('Next', () => _go(3)),
        _ => ('Done', () => _close(context, true)),
      };
      onward = FilledButton(
        key: const ValueKey('guided next'),
        style: _step == 1 && stage.tracker != null
            ? FilledButton.styleFrom(
                backgroundColor: _subjectColor,
                foregroundColor: const Color(0xFF2A2200),
              )
            : null,
        onPressed: action,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(label),
        ),
      );
    }
    final row = Row(
      spacing: 8,
      children: [
        if (_step > 0)
          OutlinedButton(
            key: const ValueKey('guided back'),
            onPressed: stage.following
                ? null
                : () => _go(_step == 3 && !_follows ? 1 : _step - 1),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text('Back'),
            ),
          ),
        Expanded(child: onward),
      ],
    );
    // Followed already from this box: following anew is a choice, on a
    // line of its own (three buttons do not fit a phone's width).
    if (_step == 1 && _follows && _followedAsMarked && !stage.following) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          OutlinedButton(
            key: const ValueKey('guided follow again'),
            onPressed: stage.canFollow ? _followIt : null,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text('Follow again'),
            ),
          ),
          row,
        ],
      );
    }
    return row;
  }

  Widget _guidedTop(BuildContext context, {required bool wide}) => Row(
    spacing: 8,
    children: [
      TextButton(
        key: const ValueKey('guided cancel'),
        onPressed: () => _close(context, false),
        child: const Text('Cancel'),
      ),
      Expanded(
        child: Text(
          wide
              ? 'Follow a subject · ${p.basename(stage.path)}'
              : 'Follow a subject',
          key: const ValueKey('subject title'),
          textAlign: wide ? TextAlign.start : TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      // What was set before is kept when the stage opens again (owner,
      // 2026-12-01): this is the way to drop it.
      if (stage.hasWork)
        IconButton(
          key: const ValueKey('guided start over'),
          tooltip: 'Start over',
          visualDensity: VisualDensity.compact,
          onPressed: stage.following ? null : () => _startOver(context),
          icon: const Icon(Icons.restart_alt, size: 20),
        ),
      MutedText('${_stepShown + 1} of $_steps', size: 12),
    ],
  );

  // The stage is done: its page closes, or the page it is part of is
  // told.
  void _close(BuildContext context, bool keep) {
    final told = widget.onClose;
    if (told != null) {
      told(keep);
    } else {
      Navigator.of(context).pop(keep);
    }
  }

  // Back to the first step with nothing set; asked first when there are
  // keyframes to lose.
  Future<void> _startOver(BuildContext context) async {
    if (stage.track.isNotEmpty) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Start over?'),
          content: const Text(
            'The subject\'s box and the window\'s keyframes are dropped. '
            'The shape and the zoom stay.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep them'),
            ),
            FilledButton(
              key: const ValueKey('guided start over yes'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Start over'),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) {
        return;
      }
    }
    stage.startOver();
    _go(0);
  }

  Widget _guidedWide(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
        child: _guidedTop(context, wide: true),
      ),
      const Divider(height: 1),
      Expanded(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, c) => _picture(
                          c,
                          _stepTool,
                          keyframe: _placing,
                          correction: !_placing,
                        ),
                      ),
                    ),
                    if (_step > 0) _scrub(),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            SizedBox(
              width: 360,
              child: ColoredBox(
                color: cardBackground,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: _stepHead(context),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: _stepBody(),
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: _stepButtons(context),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _guidedPhone(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
        child: _guidedTop(context, wide: false),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: _stepHead(context),
      ),
      Flexible(
        flex: 3,
        child: AspectRatio(
          aspectRatio: stage.width / stage.height,
          child: LayoutBuilder(
            builder: (_, c) => _picture(
              c,
              _stepTool,
              keyframe: _placing,
              correction: !_placing,
            ),
          ),
        ),
      ),
      if (_step > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: _scrub(),
        ),
      Flexible(
        flex: 4,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: _stepBody(),
        ),
      ),
      const Divider(height: 1),
      Padding(padding: const EdgeInsets.all(12), child: _stepButtons(context)),
    ],
  );

  // -- the two layouts -------------------------------------------------------

  Widget _top(BuildContext context, {required bool wide}) => Row(
    spacing: 8,
    children: [
      Expanded(
        child: Text(
          wide
              ? 'Follow a subject · ${p.basename(stage.path)}'
              : 'Follow a subject',
          key: const ValueKey('subject title'),
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      TextButton(
        key: const ValueKey('subject steps'),
        onPressed: () => _go(_step),
        child: Text(wide ? 'Back to the steps' : 'Steps'),
      ),
      FilledButton(
        key: const ValueKey('subject done'),
        onPressed: () => _close(context, true),
        child: const Text('Done'),
      ),
    ],
  );

  Widget _wide(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: _top(context, wide: true),
      ),
      const Divider(height: 1),
      Expanded(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, c) => _picture(c, _tool, keyframe: true),
                      ),
                    ),
                    _transport(wide: true),
                    _timeline(),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            SizedBox(
              width: 330,
              child: ColoredBox(
                color: cardBackground,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      // The subject is drawn only where it is followed.
                      if (_follows) ...[
                        _heading('1 · SUBJECT'),
                        _subjectStep(withTool: true),
                        const Divider(),
                      ],
                      _heading('${_follows ? 2 : 1} · CROP WINDOW'),
                      _windowStep(),
                      const Divider(),
                      _heading('${_follows ? 3 : 2} · KEYFRAMES'),
                      _keyframesStep(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _phone(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: _top(context, wide: false),
      ),
      // The picture takes what the controls leave, never more than its
      // own height at this width. A drag on it does what the tab shown is
      // about: the subject's box on the first, the window on the others.
      Flexible(
        flex: 3,
        child: AspectRatio(
          aspectRatio: stage.width / stage.height,
          child: LayoutBuilder(
            builder: (_, c) => _picture(
              c,
              _tab == 0 ? SubjectTool.subject : SubjectTool.window,
              keyframe: true,
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: _timeline(),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: _transport(wide: false),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: SegmentedButton<int>(
          key: const ValueKey('subject tabs'),
          showSelectedIcon: false,
          segments: [
            if (_follows) const ButtonSegment(value: 0, label: Text('Subject')),
            const ButtonSegment(value: 1, label: Text('Window')),
            const ButtonSegment(value: 2, label: Text('Keyframes')),
          ],
          selected: {_tab},
          onSelectionChanged: (picked) => setState(() => _tab = picked.first),
        ),
      ),
      Flexible(
        flex: 4,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: switch (_tab) {
            0 => _subjectStep(withTool: false),
            1 => _windowStep(),
            _ => _keyframesStep(),
          },
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    debugLabel: 'the subject stage',
    onKeyEvent: _playKey,
    child: ListenableBuilder(
      listenable: stage,
      builder: (context, _) => Material(
        color: pageBackground,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, c) {
              final wide = c.maxWidth >= subjectStageWide;
              if (_fine) {
                return wide ? _wide(context) : _phone(context);
              }
              return wide ? _guidedWide(context) : _guidedPhone(context);
            },
          ),
        ),
      ),
    ),
  );

  // The space bar plays and stops, as the player's button does (owner,
  // 2026-12-11; spec §10.160): on every step and in the fine-tuning, with
  // a keyboard on a tablet as well. Not while a subject is being followed,
  // when the picture is the following's. The page takes the key before a
  // button that has the focus does, so Space never presses one here.
  KeyEventResult _playKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.space ||
        stage.following ||
        FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    if (stage.playing) {
      stage.pause();
    } else {
      unawaited(stage.play());
    }
    return KeyEventResult.handled;
  }
}

/// The frame with what lies on it: the window with the rest dimmed, the
/// way the window goes, and the subject's box. With [cut] only the
/// window's part of the frame, and nothing on it.
class _PicturePainter extends CustomPainter {
  _PicturePainter({
    required this.image,
    required this.window,
    required this.cut,
    required this.box,
    required this.path,
    this.middle = false,
  });

  /// Whether the window's middle is marked: where a finger puts it.
  final bool middle;

  final ui.Image image;

  /// In fractions of the picture, as [box] and [path] are.
  final Rect? window;
  final bool cut;
  final Rect? box;
  final List<Offset> path;

  Rect _on(Rect r, Size size) => Rect.fromLTRB(
    r.left * size.width,
    r.top * size.height,
    r.right * size.width,
    r.bottom * size.height,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final all = Offset.zero & size;
    final smooth = Paint()..filterQuality = FilterQuality.medium;
    final w = window;
    if (cut && w != null) {
      canvas.drawImageRect(image, _on(w, whole.size), all, smooth);
      return;
    }
    canvas.drawImageRect(image, whole, all, smooth);
    if (w != null) {
      final kept = _on(w, size);
      canvas
        ..drawPath(
          Path.combine(
            PathOperation.difference,
            Path()..addRect(all),
            Path()..addRect(kept),
          ),
          Paint()..color = const Color(0x8C000000),
        )
        ..drawRect(
          kept.deflate(1),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = accent,
        );
      if (middle) {
        // A cross at the window's middle.
        final cross = Paint()
          ..strokeWidth = 2
          ..color = accent;
        final c = kept.center;
        canvas
          ..drawLine(c - const Offset(9, 0), c + const Offset(9, 0), cross)
          ..drawLine(c - const Offset(0, 9), c + const Offset(0, 9), cross);
      }
    }
    if (path.length > 1) {
      final way = Path()
        ..moveTo(path.first.dx * size.width, path.first.dy * size.height);
      for (final point in path.skip(1)) {
        way.lineTo(point.dx * size.width, point.dy * size.height);
      }
      canvas.drawPath(
        way,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = accent,
      );
    }
    for (final point in path) {
      canvas.drawCircle(
        Offset(point.dx * size.width, point.dy * size.height),
        3.5,
        Paint()..color = accent,
      );
    }
    final b = box;
    if (b != null) {
      final rect = _on(b, size);
      canvas
        ..drawRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = const Color(0x99000000),
        )
        ..drawRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = _subjectColor,
        );
    }
  }

  // Cheap to draw, and the path's points change with the window's size.
  @override
  bool shouldRepaint(_PicturePainter old) => true;
}

/// What the stage says while it follows: with how far it is once the
/// engine has said (spec §10.137).
String followingText(double? progress) => progress == null || progress <= 0
    ? 'Following the subject…'
    : 'Following the subject… ${(progress * 100).floor()} %';
