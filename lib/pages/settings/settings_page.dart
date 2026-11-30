/// The phones' Settings page: units, the default colour profile, output
/// names, hardware encoding, and the tank sensor names with their order
/// (the sensors of the dive logs the app keeps, and of Garmin logs picked
/// as files: a phone has no folder to scan).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uwmedia_app/app/services.dart';
import 'package:uwmedia_app/core/units/units.dart';
import 'package:uwmedia_app/pages/settings/settings_controller.dart';
import 'package:uwmedia_app/pages/shared/watermarks_section.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.services,
    this.bundledColorYaml,
  });

  final AppServices services;

  /// The bundled profiles' text; read from the assets when not given.
  final String? bundledColorYaml;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  SettingsController? controller;

  @override
  void initState() {
    super.initState();
    final given = widget.bundledColorYaml;
    (given == null
            ? rootBundle.loadString('assets/color.yaml')
            : Future.value(given))
        .then((yaml) {
          if (!mounted) {
            return;
          }
          setState(
            () => controller = SettingsController(
              config: widget.services.config,
              home: widget.services.home,
              bundledColorYaml: yaml,
              onUnitsChanged: () => widget.services.unitsRevision.value++,
            ),
          );
        });
  }

  @override
  void dispose() {
    controller?.dispose();
    super.dispose();
  }

  Widget _choice<T>(
    String label,
    T value,
    Map<T, String> items,
    ValueChanged<T> onChanged,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label),
      DropdownButton<T>(
        isExpanded: true,
        value: value,
        items: [
          for (final MapEntry(:key, :value) in items.entries)
            DropdownMenuItem(
              value: key,
              child: Text(value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => onChanged(v as T),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => PageFrame(
        title: 'Settings',
        children: [
          SectionCard(
            title: 'Units',
            children: [
              _choice(
                'Depths, pressures and temperatures everywhere in the app',
                c.units,
                {for (final s in UnitSystem.values) s: s.label},
                (v) => c.units = v,
              ),
            ],
          ),
          SectionCard(
            title: 'Colour and output',
            children: [
              _choice('Colour profile', c.profile, {
                for (final name in c.profiles) name: name,
              }, (v) => c.profile = v),
              _choice('Output names', c.filenameFormat, {
                for (final label in c.filenameFormats) label: label,
              }, (v) => c.filenameFormat = v),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Hardware encoding'),
                subtitle: const MutedText(
                  "Use the phone's video encoder: much faster, and the "
                  'usual choice.',
                  size: 12,
                ),
                value: c.hwAccel,
                onChanged: (v) => c.hwAccel = v,
              ),
            ],
          ),
          WatermarksSection(services: widget.services),
          if (c.statusText.isNotEmpty) MutedText(c.statusText, size: 13),
        ],
      ),
    );
  }
}
