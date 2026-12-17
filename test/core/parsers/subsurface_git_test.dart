// Subsurface's cloud keeps a log as text files in folders (spec
// §10.170): turned into the `.ssrf` document, they give the dives the
// same log gives as a `.ssrf` file. The files here are written by hand,
// by the rules of Subsurface's own writer (`core/save-git.cpp`).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uwmedia_app/core/parsers/subsurface.dart';
import 'package:uwmedia_app/core/parsers/subsurface_git.dart';

Uint8List _b(String text) => Uint8List.fromList(utf8.encode(text));

// One dive as Subsurface's cloud holds it.
const _dive = '''
duration 4:30 min
rating 4
visibility 3
tags "reef", "photo"
divesiteid 0a1b2c3d
divemaster "A guide"
buddy "A buddy"
suit "5 mm"
notes "First line
\tsecond line with a \\"quote\\" in it"
cylinder vol=11.100l workpressure=207.000bar description="AL80" o2=32.0% start=200.000bar end=120.000bar
cylinder vol=7.000l description="Stage" o2=50.0% start=180.000bar end=170.000bar depth=21.000m
weightsystem weight=4.000kg description="belt"
''';

const _computer = '''
model "Shearwater Perdix"
deviceid 1234abcd
diveid 89abcdef
maxdepth 18.500m
meandepth 11.200m
airtemp 29.000°C
watertemp 26.000°C
surfacepressure 1.013bar
keyvalue "Serial" "ABC123"
keyvalue "Deco model" "GF 30/70"
event 0:00 type=25 flags=1 value=32 name="gaschange" cylinder=0 o2=32.0%
event 3:00 type=25 flags=2 value=50 name="gaschange" cylinder=1 o2=50.0%
  0:00 0.000m 27.000°C 200.000bar:0 ndl=99:00
  0:30 6.200m 199.000bar:0
  1:00 12.400m 26.500°C 195.000bar:0 ndl=60:00 cns=1%
  1:30 18.500m 26.000°C 190.000bar:0 ndl=0:00 tts=6:00 in_deco=1 stoptime=1:00 stopdepth=3.000m
  2:00 18.000m 185.000bar:0 heartbeat=92
  3:00 9.000m 180.000bar:1 tts=3:00
  3:30 5.000m 176.000bar:1 ndl=99:00 tts=1:00 in_deco=0 stoptime=0:00 stopdepth=0.000m
  4:30 0.000m 27.500°C 170.000bar:1
''';

// The same dive as a `.ssrf` file has it.
const _ssrf = '''
<divelog program='subsurface' version='3'>
<divesites>
<site uuid='0a1b2c3d' name='Blå hålet' gps='11.123456 -68.654321'/>
</divesites>
<dives>
<dive number='12' date='2026-12-15' time='10:30:05' duration='4:30 min' divesiteid='0a1b2c3d'>
  <cylinder size='11.1 l' workpressure='207.0 bar' description='AL80' o2='32.0%' start='200.0 bar' end='120.0 bar' />
  <cylinder size='7.0 l' description='Stage' o2='50.0%' start='180.0 bar' end='170.0 bar' />
  <divecomputer model='Shearwater Perdix'>
  <depth max='18.5 m' mean='11.2 m' />
  <temperature water='26.0 C' air='29.0 C' />
  <extradata key='Serial' value='ABC123' />
  <extradata key='Deco model' value='GF 30/70' />
  <event time='0:00 min' type='25' flags='1' value='32' name='gaschange' cylinder='0' o2='32.0%' />
  <event time='3:00 min' type='25' flags='2' value='50' name='gaschange' cylinder='1' o2='50.0%' />
  <sample time='0:00 min' depth='0.0 m' temp='27.0 C' pressure0='200.0 bar' ndl='99:00 min' />
  <sample time='0:30 min' depth='6.2 m' pressure0='199.0 bar' />
  <sample time='1:00 min' depth='12.4 m' temp='26.5 C' pressure0='195.0 bar' ndl='60:00 min' cns='1%' />
  <sample time='1:30 min' depth='18.5 m' temp='26.0 C' pressure0='190.0 bar' ndl='0:00 min' tts='6:00 min' in_deco='1' stoptime='1:00 min' stopdepth='3.0 m' />
  <sample time='2:00 min' depth='18.0 m' pressure0='185.0 bar' heartbeat='92' />
  <sample time='3:00 min' depth='9.0 m' pressure1='180.0 bar' tts='3:00 min' />
  <sample time='3:30 min' depth='5.0 m' pressure1='176.0 bar' ndl='99:00 min' tts='1:00 min' in_deco='0' stoptime='0:00 min' stopdepth='0.0 m' />
  <sample time='4:30 min' depth='0.0 m' temp='27.5 C' pressure1='170.0 bar' />
  </divecomputer>
</dive>
</dives>
</divelog>
''';

void main() {
  final files = <String, Uint8List>{
    '00-Subsurface': _b('version 3\n'),
    '01-Divesites/Site-0a1b2c3d': _b(
      'name "Blå hålet"\ndescription ""\nnotes ""\ngps 11.123456 -68.654321\n',
    ),
    '2026/12/15-Tue-10=30=05/Dive-12': _b(_dive),
    '2026/12/15-Tue-10=30=05/Divecomputer': _b(_computer),
  };

  test('a dive of the cloud reads as the same dive of a .ssrf file', () {
    final xml = subsurfaceGitToXml(files);
    final fromCloud = parseSubsurface(_b(xml), 'cloud.ssrf');
    final fromFile = parseSubsurface(_b(_ssrf), 'cloud.ssrf');
    expect(fromFile, hasLength(1));
    expect(fromCloud, hasLength(1));
    expect(
      jsonEncode(fromCloud.single.toJson()),
      jsonEncode(fromFile.single.toJson()),
    );
    // And it holds what was written: the place, the computer, the
    // samples with what they carry on from the ones before.
    final dive = fromCloud.single;
    expect(dive.toJson().toString(), contains('Shearwater Perdix'));
    expect(dive.waypoints, hasLength(8));
    expect(dive.waypoints[3].depth, 18.5);
    expect(dive.waypoints.last.depth, 0);
  });

  test('the folders: a trip, a month and a year in a name, a second name', () {
    final more = <String, Uint8List>{
      // In a trip's folder.
      '2026/11/02-Bonaire/03-Tue-08=15=00/Dive-7': _b('duration 30:00 min\n'),
      '2026/11/02-Bonaire/03-Tue-08=15=00/Divecomputer': _b(
        'model "A"\n  0:00 0.000m\n 30:00 0.000m\n',
      ),
      '2026/11/02-Bonaire/00-Trip': _b('date 2026-11-02\nlocation "Bonaire"\n'),
      // A trip that runs into the next month and the next year: the
      // dive's own month and year are in its folder's name.
      '2026/12/28-Trip/2027-01-02-Sat-09=00=00/Dive-9': _b(
        'duration 20:00 min\n',
      ),
      '2026/12/28-Trip/2027-01-02-Sat-09=00=00/Divecomputer': _b(
        'model "A"\n  0:00 0.000m\n 20:00 0.000m\n',
      ),
      // Two dives at one time: Subsurface adds to the second's name. Two
      // computers on it, and no number.
      '2026/12/15-Tue-10=30=05~1a2b/Dive': _b('duration 10:00 min\n'),
      '2026/12/15-Tue-10=30=05~1a2b/Divecomputer-001': _b(
        'model "First"\n  0:00 0.000m\n 10:00 0.000m\n',
      ),
      '2026/12/15-Tue-10=30=05~1a2b/Divecomputer-002': _b(
        'model "Second"\n  0:00 0.000m\n 10:00 0.000m\n',
      ),
      // Not dives.
      '2026/12/15-Tue-10=30=05~1a2b/Pictures/+00=01=00': _b(
        'filename "a.jpg"\n',
      ),
      '02-Filterpresets/Preset-000': _b('name "x"\n'),
    };
    final dives = parseSubsurface(_b(subsurfaceGitToXml(more)), 'cloud.ssrf');
    expect(
      [for (final dive in dives) dive.startTime.toIso8601String()]..sort(),
      [
        '2026-11-03T08:15:00.000Z',
        '2026-12-15T10:30:05.000Z',
        '2027-01-02T09:00:00.000Z',
      ],
    );
  });

  test("a folder's name: the day and the time, the month and year if said", () {
    expect(diveFolder('15-Tue-10=30=05'), (
      year: null,
      month: null,
      day: 15,
      time: '10:30:05',
    ));
    expect(diveFolder('2027-01-02-Sat-09=00=00~ab12')!.year, 2027);
    expect(diveFolder('01-02-Sat-09:00:00')!.month, 1);
    expect(diveFolder('02-Bonaire'), isNull);
    expect(diveFolder('Pictures'), isNull);
    expect(diveFolder('12'), isNull);
  });

  test('no dives: an empty log, not an error', () {
    expect(
      parseSubsurface(
        _b(subsurfaceGitToXml({'00-Subsurface': _b('version 3\n')})),
        'cloud.ssrf',
      ),
      isEmpty,
    );
  });
}
