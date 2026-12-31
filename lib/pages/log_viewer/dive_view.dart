/// One dive as UWMedia reads it: its fields, tanks and sensors, the
/// depth profile with the deco ceiling, the PO2 strip of a rebreather and
/// the events. The Log Viewer's dive card on a computer and the Dives page
/// on a phone (spec §10.263) show the same.
library;

import 'package:flutter/material.dart';
import 'package:uwmedia_app/app/theme.dart';
import 'package:uwmedia_app/core/pages/log_viewer.dart';
import 'package:uwmedia_app/pages/log_viewer/dive_charts.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

const _textColor = Color(0xFFE0E0E0);

class DiveView extends StatelessWidget {
  const DiveView({super.key, required this.details});

  final DiveDetails details;

  @override
  Widget build(BuildContext context) {
    final d = details;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        MutedText(
          d.file + (d.format.isEmpty ? '' : ' · ${d.format}'),
          size: 11,
        ),
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            _field('Start', d.start),
            _field('End', d.end),
            _field('Time zone', d.timezone),
            _field('Duration', d.duration),
            _field('Max depth', d.maxDepth),
            _field('Avg depth', d.avgDepth),
            _field('Water temp (min)', d.tempMin),
            _field('Water temp (max)', d.tempMax),
            _field('Dive computer', d.device, width: 316),
            _field('Latitude', d.lat),
            _field('Longitude', d.lng),
            _field('Exit latitude', d.exitLat),
            _field('Exit longitude', d.exitLng),
            _field('Rebreather', d.rebreather, width: 316),
          ],
        ),
        const MutedText('Tanks / sensors', size: 11),
        // Wider than a phone: it scrolls sideways there.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _tanks(d),
        ),
        ProfileChart(
          samples: d.samples,
          depthUnit: d.depthUnit,
          showCeiling: d.hasCeiling,
        ),
        Po2Chart(samples: d.po2Samples),
        // Only where there is nothing to draw: how many samples and what
        // they hold is not said (owner on the Mac, 2026-12-27; spec
        // §10.278).
        if (d.sampleCount == 0)
          const MutedText('No dive profile in the log', size: 11),
        if (d.events.isNotEmpty) ...[
          const MutedText('Events', size: 11),
          for (final line in d.events)
            Text(
              line,
              style: const TextStyle(
                color: _textColor,
                fontSize: 11,
                fontFamily: 'monospace',
                fontFamilyFallback: ['Menlo', 'Consolas'],
              ),
            ),
        ],
      ],
    );
  }

  Widget _field(String label, String value, {double width = 150}) =>
      value.isEmpty
      ? const SizedBox.shrink()
      : SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 1,
            children: [
              MutedText(label, size: 11),
              SelectableText(
                value,
                style: const TextStyle(color: _textColor, fontSize: 13),
              ),
            ],
          ),
        );

  Widget _tanks(DiveDetails d) {
    if (d.tanks.isEmpty) {
      return const Text(
        'No tank data in this dive',
        style: TextStyle(color: _textColor, fontSize: 12),
      );
    }
    Widget line(List<(String, double, bool)> cells, {bool head = false}) => Row(
      spacing: 8,
      children: [
        for (final (text, width, selectable) in cells)
          SizedBox(
            width: width,
            child: selectable && !head
                ? SelectableText(
                    text,
                    maxLines: 1,
                    style: const TextStyle(color: _textColor, fontSize: 12),
                  )
                : Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: head ? mutedText : _textColor,
                      fontSize: head ? 11 : 12,
                    ),
                  ),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        line(head: true, [
          ('#', 20, false),
          ('Sensor', 80, false),
          ('Serial', 95, false),
          ('Name', 90, false),
          ('Mix', 70, false),
          ('Start', 65, false),
          ('End', 65, false),
        ]),
        for (final t in d.tanks)
          line([
            ('${t.index}', 20, false),
            (t.key, 80, true),
            (t.serial, 95, true),
            (t.name, 90, false),
            (t.mix, 70, false),
            (t.startPressure, 65, false),
            (t.endPressure, 65, false),
          ]),
      ],
    );
  }
}
