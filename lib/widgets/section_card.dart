import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/theme.dart';

/// A titled card: a bold title over a column of content (the panes of the
/// Python pages).
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          if (title != null)
            Text(
              title!,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
          ...children,
        ],
      ),
    ),
  );
}

/// A line in the hint grey.
class MutedText extends StatelessWidget {
  const MutedText(this.text, {super.key, this.size = 12, this.maxLines});

  final String text;
  final double size;

  /// With a number, the text is cut there with an ellipsis.
  final int? maxLines;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    style: TextStyle(color: mutedText, fontSize: size),
  );
}

/// How wide a [PageFrame]'s cards are at most.
const pageFrameMaxWidth = 700.0;

/// Says that the page's title stands in the bar above it (the phone's
/// frame, with the menu behind its button), so a [PageFrame] under it
/// leaves its own title out: the name was shown twice (owner on the
/// iPhone, 2026-12-19; spec §10.237).
class TitleInBar extends InheritedWidget {
  const TitleInBar({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TitleInBar>() != null;

  @override
  bool updateShouldNotify(TitleInBar oldWidget) => false;
}

/// The frame of a page: its title over its cards, scrolling, no wider
/// than [maxWidth]. The title is left out under a [TitleInBar].
class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.title,
    required this.children,
    this.maxWidth = pageFrameMaxWidth,
  });

  final String title;
  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (!TitleInBar.of(context))
              Text(
                title,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ...children,
          ],
        ),
      ),
    ),
  );
}

/// A short line in the hint grey with the rest behind an info mark: the
/// pointer over it on a computer, a tap on a phone ([more], shown as a
/// tooltip). For what a page need not say to everyone every time (0.2
/// fixing FIX3).
class MutedHint extends StatelessWidget {
  const MutedHint(this.text, {super.key, required this.more, this.size = 12});

  final String text;
  final String more;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      Flexible(child: MutedText(text, size: size)),
      InfoTip(more, size: size + 5),
    ],
  );
}

/// An info mark with a text behind it: the pointer over it on a computer,
/// a tap on a phone. For what a page need not say to everyone every time
/// (owner on the phones, 2026-12-17: the lines took too much space).
class InfoTip extends StatelessWidget {
  const InfoTip(this.text, {super.key, this.size = 18});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: text,
    triggerMode: TooltipTriggerMode.tap,
    showDuration: const Duration(seconds: 12),
    constraints: const BoxConstraints(maxWidth: 320),
    padding: const EdgeInsets.all(10),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Icon(Icons.info_outline, size: size, color: mutedText),
    ),
  );
}
