/// The dives of Subsurface's cloud (spec §10.170). The cloud keeps a
/// log as a git repository of text files in folders (Subsurface's
/// `core/save-git.cpp`, format version 3), which hold what a `.ssrf` file
/// holds, written differently. The files are turned into the `.ssrf`
/// document here, so that the one reader of Subsurface's logs
/// (`subsurface.dart`) reads both.
///
/// The folders: `yyyy/mm/` and in it a dive's folder
/// (`dd-Www-hh=mm=ss`, the day, the weekday and the time; with the month
/// or the year and the month before it when they are not the folder's),
/// or a trip's folder (`dd-Place`) that holds dives' folders. In a dive's
/// folder `Dive-<number>` and `Divecomputer`, `Divecomputer-001`… The
/// dive sites are `01-Divesites/Site-<id>`.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

/// A word of a line: bare (`notrip`, `42:10`), a quoted text (`"Reef"`),
/// or a name with either after `=` (`o2=32.0%`, `name="gaschange"`).
typedef _Word = ({String? key, String value});

// The lines of a file, each as its words. A quoted text may run over
// several lines: Subsurface writes a line break in it as a break and a
// tab.
List<List<_Word>> _lines(String text) {
  final lines = <List<_Word>>[];
  var words = <_Word>[];
  var at = 0;
  void endLine() {
    if (words.isNotEmpty) {
      lines.add(words);
      words = [];
    }
  }

  while (at < text.length) {
    final c = text[at];
    if (c == '\n') {
      endLine();
      at++;
    } else if (c == ' ' || c == '\t' || c == '\r') {
      at++;
    } else {
      final start = at;
      String? key;
      final bare = StringBuffer();
      String? quoted;
      while (at < text.length) {
        final ch = text[at];
        if (ch == '"') {
          // A quoted text, to its closing mark.
          final buffer = StringBuffer();
          at++;
          while (at < text.length && text[at] != '"') {
            if (text[at] == r'\' && at + 1 < text.length) {
              buffer.write(text[at + 1]);
              at += 2;
            } else if (text[at] == '\n') {
              buffer.write('\n');
              at++;
              if (at < text.length && text[at] == '\t') {
                at++;
              }
            } else {
              buffer.write(text[at]);
              at++;
            }
          }
          at++;
          quoted = buffer.toString();
          break;
        }
        if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
          break;
        }
        if (ch == '=' && key == null && at > start) {
          key = bare.toString();
          bare.clear();
          at++;
          continue;
        }
        bare.write(ch);
        at++;
      }
      words.add((key: key, value: quoted ?? bare.toString()));
    }
  }
  endLine();
  return lines;
}

String _text(Uint8List bytes) => utf8.decode(bytes, allowMalformed: true);

final _number = RegExp(r'^-?[0-9]*\.?[0-9]+');

// "12.300m" as "12.3 m", "24.000°C" as "24.0 C", "200.000bar" as
// "200.0 bar": the forms the `.ssrf` file has. `null` for another unit.
String? _withUnit(String value, String unit, String written) {
  if (!value.endsWith(unit)) {
    return null;
  }
  final number = double.tryParse(
    value.substring(0, value.length - unit.length),
  );
  return number == null ? null : '$number $written';
}

String _minutes(String value) => '$value min';

/// The name of a dive's folder: its day and time, and its month and year
/// when the name carries them. `null` for a folder that is no dive's.
({int? year, int? month, int day, String time})? diveFolder(String name) {
  // Without what Subsurface adds to tell two folders of one name apart.
  final tilde = name.indexOf('~');
  final plain = tilde < 0 ? name : name.substring(0, tilde);
  final match = RegExp(
    r'^(?:(?:(\d{4})-)?(\d{2})-)?(\d{2})-[A-Za-z]{3}-(\d{2})[=:](\d{2})[=:](\d{2})$',
  ).firstMatch(plain);
  if (match == null) {
    return null;
  }
  return (
    year: match.group(1) == null ? null : int.parse(match.group(1)!),
    month: match.group(2) == null ? null : int.parse(match.group(2)!),
    day: int.parse(match.group(3)!),
    time: '${match.group(4)}:${match.group(5)}:${match.group(6)}',
  );
}

void _cylinder(XmlBuilder xml, List<_Word> words) {
  xml.element(
    'cylinder',
    nest: () {
      for (final word in words.skip(1)) {
        switch (word.key) {
          case 'vol':
            final size = _withUnit(word.value, 'l', 'l');
            if (size != null) {
              xml.attribute('size', size);
            }
          case 'workpressure' || 'start' || 'end':
            final bar = _withUnit(word.value, 'bar', 'bar');
            if (bar != null) {
              xml.attribute(word.key!, bar);
            }
          case 'description' || 'o2' || 'he' || 'use':
            xml.attribute(word.key!, word.value);
        }
      }
    },
  );
}

void _sample(XmlBuilder xml, List<_Word> words) {
  xml.element(
    'sample',
    nest: () {
      xml.attribute('time', _minutes(words.first.value));
      for (final word in words.skip(1)) {
        final value = word.value;
        switch (word.key) {
          case null:
            // A number with its unit says what it is.
            final colon = value.lastIndexOf(':');
            final sensor = colon > 0 && value.contains('bar')
                ? int.tryParse(value.substring(colon + 1))
                : null;
            final plain = sensor == null ? value : value.substring(0, colon);
            if (!_number.hasMatch(plain)) {
              continue;
            }
            final bar = _withUnit(plain, 'bar', 'bar');
            final degrees = _withUnit(plain, '°C', 'C');
            final metres = _withUnit(plain, 'm', 'm');
            if (bar != null) {
              xml.attribute('pressure${sensor ?? 0}', bar);
            } else if (degrees != null) {
              xml.attribute('temp', degrees);
            } else if (metres != null) {
              xml.attribute('depth', metres);
            }
          case 'ndl' || 'tts' || 'stoptime' || 'rbt':
            xml.attribute(word.key!, _minutes(value));
          case 'stopdepth':
            xml.attribute('stopdepth', _withUnit(value, 'm', 'm') ?? value);
          case 'po2' ||
              'dc_supplied_ppo2' ||
              'sensor1' ||
              'sensor2' ||
              'sensor3' ||
              'sensor4' ||
              'sensor5' ||
              'sensor6':
            xml.attribute(word.key!, _withUnit(value, 'bar', 'bar') ?? value);
          case 'in_deco' || 'cns' || 'heartbeat' || 'bearing':
            xml.attribute(word.key!, value);
        }
      }
    },
  );
}

void _computer(XmlBuilder xml, String text) {
  final lines = _lines(text);
  String? first(String keyword) {
    for (final words in lines) {
      if (words.first.key == null &&
          words.first.value == keyword &&
          words.length > 1) {
        return words[1].value;
      }
    }
    return null;
  }

  xml.element(
    'divecomputer',
    nest: () {
      final model = first('model');
      if (model != null) {
        xml.attribute('model', model);
      }
      final dctype = first('dctype');
      if (dctype != null) {
        xml.attribute('dctype', dctype);
      }
      final max = first('maxdepth');
      final mean = first('meandepth');
      if (max != null || mean != null) {
        xml.element(
          'depth',
          nest: () {
            if (max != null) {
              xml.attribute('max', _withUnit(max, 'm', 'm') ?? max);
            }
            if (mean != null) {
              xml.attribute('mean', _withUnit(mean, 'm', 'm') ?? mean);
            }
          },
        );
      }
      final water = first('watertemp');
      final air = first('airtemp');
      if (water != null || air != null) {
        xml.element(
          'temperature',
          nest: () {
            if (water != null) {
              xml.attribute('water', _withUnit(water, '°C', 'C') ?? water);
            }
            if (air != null) {
              xml.attribute('air', _withUnit(air, '°C', 'C') ?? air);
            }
          },
        );
      }
      for (final words in lines) {
        final keyword = words.first;
        if (keyword.key != null) {
          continue;
        }
        if (keyword.value == 'keyvalue' && words.length >= 3) {
          xml.element(
            'extradata',
            nest: () {
              xml
                ..attribute('key', words[1].value)
                ..attribute('value', words[2].value);
            },
          );
        } else if (keyword.value == 'event' && words.length >= 2) {
          xml.element(
            'event',
            nest: () {
              xml.attribute('time', _minutes(words[1].value));
              for (final word in words.skip(2)) {
                if (word.key != null) {
                  xml.attribute(word.key!, word.value);
                }
              }
            },
          );
        }
      }
      // A sample starts with its time, not with a word.
      for (final words in lines) {
        final start = words.first;
        if (start.key == null && RegExp(r'^\d+:\d\d$').hasMatch(start.value)) {
          _sample(xml, words);
        }
      }
    },
  );
}

/// The `.ssrf` document of the repository's [files] (each by its path,
/// `/` between the folders): its dive sites and every dive, in the
/// order of their folders.
String subsurfaceGitToXml(Map<String, Uint8List> files) {
  // The dives' folders, each with its files.
  final dives = <String, Map<String, Uint8List>>{};
  final sites = <String, Uint8List>{};
  for (final MapEntry(:key, :value) in files.entries) {
    final parts = key.split('/');
    final name = parts.last;
    if (parts.length == 2 &&
        parts.first == '01-Divesites' &&
        name.startsWith('Site-')) {
      sites[name.substring(5)] = value;
    } else if (parts.length >= 2 &&
        (name == 'Dive' ||
            name.startsWith('Dive-') ||
            name.startsWith('Divecomputer')) &&
        diveFolder(parts[parts.length - 2]) != null) {
      (dives[parts.sublist(0, parts.length - 1).join('/')] ??= {})[name] =
          value;
    }
  }

  final xml = XmlBuilder()..processing('xml', 'version="1.0"');
  xml.element(
    'divelog',
    nest: () {
      xml
        ..attribute('program', 'subsurface')
        ..attribute('version', '3');
      xml.element(
        'divesites',
        nest: () {
          for (final MapEntry(:key, :value) in sites.entries) {
            xml.element(
              'site',
              nest: () {
                xml.attribute('uuid', key);
                for (final words in _lines(_text(value))) {
                  final keyword = words.first.value;
                  if (keyword == 'name' && words.length > 1) {
                    xml.attribute('name', words[1].value);
                  } else if (keyword == 'gps' && words.length > 2) {
                    xml.attribute('gps', '${words[1].value} ${words[2].value}');
                  }
                }
              },
            );
          }
        },
      );
      xml.element(
        'dives',
        nest: () {
          for (final path in dives.keys.toList()..sort()) {
            final parts = path.split('/');
            final folder = diveFolder(parts.last)!;
            // The year and the month: the name's own, else the folders'.
            final year =
                folder.year ??
                (parts.isNotEmpty ? int.tryParse(parts[0]) : null);
            final month =
                folder.month ??
                (parts.length > 1 ? int.tryParse(parts[1]) : null);
            if (year == null || month == null) {
              continue;
            }
            final inFolder = dives[path]!;
            final diveName = inFolder.keys.firstWhere(
              (name) => name == 'Dive' || name.startsWith('Dive-'),
              orElse: () => '',
            );
            final lines = diveName.isEmpty
                ? const <List<_Word>>[]
                : _lines(_text(inFolder[diveName]!));
            xml.element(
              'dive',
              nest: () {
                if (diveName.startsWith('Dive-')) {
                  xml.attribute('number', diveName.substring(5));
                }
                xml
                  ..attribute(
                    'date',
                    '${year.toString().padLeft(4, '0')}-'
                        '${month.toString().padLeft(2, '0')}-'
                        '${folder.day.toString().padLeft(2, '0')}',
                  )
                  ..attribute('time', folder.time);
                for (final words in lines) {
                  final keyword = words.first.value;
                  if (keyword == 'duration' && words.length > 1) {
                    xml.attribute('duration', _minutes(words[1].value));
                  } else if (keyword == 'divesiteid' && words.length > 1) {
                    xml.attribute('divesiteid', words[1].value);
                  }
                }
                for (final words in lines) {
                  if (words.first.key == null &&
                      words.first.value == 'cylinder') {
                    _cylinder(xml, words);
                  }
                }
                final computers =
                    inFolder.keys
                        .where((name) => name.startsWith('Divecomputer'))
                        .toList()
                      ..sort();
                for (final name in computers) {
                  _computer(xml, _text(inFolder[name]!));
                }
              },
            );
          }
        },
      );
    },
  );
  return xml.buildDocument().toXmlString();
}
