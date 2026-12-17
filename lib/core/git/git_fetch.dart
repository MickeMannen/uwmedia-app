/// As much of git as reading the newest state of one branch from a server
/// takes (spec §10.170; `docs/design/subsurface-cloud.md`, way A): the
/// lines git's protocol is spoken in, the request for what a commit
/// needs, the packed file that comes back, and the walk from the commit
/// to its files. No I/O here: the caller does the two HTTP requests.
/// Nothing is ever written to a repository.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

/// What does not read as git's protocol or as a packed file.
class GitFormatException implements Exception {
  const GitFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One line of the protocol with its four-digit length before it.
Uint8List pktLine(String text) {
  final body = utf8.encode(text);
  final length = (body.length + 4).toRadixString(16).padLeft(4, '0');
  return Uint8List.fromList([...ascii.encode(length), ...body]);
}

/// The line that ends a group of lines.
final Uint8List pktFlush = ascii.encode('0000');

/// The lines of [bytes] from [start] on; `null` for a line that ends a
/// group. Stops where the bytes end.
List<Uint8List?> pktLines(Uint8List bytes, [int start = 0]) {
  final lines = <Uint8List?>[];
  var at = start;
  while (at + 4 <= bytes.length) {
    final length = int.tryParse(
      ascii.decode(bytes.sublist(at, at + 4)),
      radix: 16,
    );
    if (length == null) {
      throw const GitFormatException('The server did not answer as git does');
    }
    if (length < 4) {
      // 0000 ends a group; 0001 and 0002 part one (the newer protocol).
      lines.add(null);
      at += 4;
      continue;
    }
    if (at + length > bytes.length) {
      throw const GitFormatException("The server's answer is cut short");
    }
    lines.add(Uint8List.sublistView(bytes, at + 4, at + length));
    at += length;
  }
  return lines;
}

/// What a server says it has (the answer to
/// `info/refs?service=git-upload-pack`): each branch and tag with the
/// commit it stands at, and what the server can do.
({Map<String, String> refs, Set<String> capabilities}) parseRefs(
  Uint8List body,
) {
  final refs = <String, String>{};
  final capabilities = <String>{};
  for (final line in pktLines(body)) {
    if (line == null) {
      continue;
    }
    var text = utf8.decode(line, allowMalformed: true);
    if (text.startsWith('#')) {
      continue;
    }
    final zero = text.indexOf('\u0000');
    if (zero >= 0) {
      capabilities.addAll(
        text.substring(zero + 1).trim().split(' ').where((c) => c.isNotEmpty),
      );
      text = text.substring(0, zero);
    }
    text = text.trim();
    final space = text.indexOf(' ');
    if (space != 40) {
      continue;
    }
    refs[text.substring(space + 1)] = text.substring(0, 40);
  }
  return (refs: refs, capabilities: capabilities);
}

/// The request for everything the commit [want] needs. Where the server
/// can leave the history out ([capabilities] has `shallow`), only the
/// commit itself is asked for: its folders and files, not what was there
/// before.
Uint8List uploadPackRequest(String want, Set<String> capabilities) {
  final wanted = [
    for (final ability in const ['side-band-64k', 'ofs-delta'])
      if (capabilities.contains(ability)) ability,
    'agent=uwmedia',
  ].join(' ');
  return Uint8List.fromList([
    ...pktLine('want $want $wanted\n'),
    if (capabilities.contains('shallow')) ...pktLine('deepen 1\n'),
    ...pktFlush,
    ...pktLine('done\n'),
  ]);
}

/// The packed file in the server's answer to [uploadPackRequest]. Throws
/// a [GitFormatException] with the server's own words when it refused.
Uint8List packOf(Uint8List response) {
  final pack = BytesBuilder(copy: false);
  var at = 0;
  bool packHere() =>
      at + 4 <= response.length &&
      response[at] == 0x50 &&
      response[at + 1] == 0x41 &&
      response[at + 2] == 0x43 &&
      response[at + 3] == 0x4b;
  while (at + 4 <= response.length) {
    if (packHere()) {
      // No side band: the packed file follows as it is.
      return Uint8List.sublistView(response, at);
    }
    final length = int.tryParse(
      ascii.decode(response.sublist(at, at + 4), allowInvalid: true),
      radix: 16,
    );
    if (length == null) {
      throw const GitFormatException('The server did not answer as git does');
    }
    if (length < 4) {
      at += 4;
      continue;
    }
    if (at + length > response.length) {
      throw const GitFormatException("The server's answer is cut short");
    }
    final line = Uint8List.sublistView(response, at + 4, at + length);
    at += length;
    if (line.isEmpty) {
      continue;
    }
    switch (line[0]) {
      case 1:
        pack.add(Uint8List.sublistView(line, 1));
      case 2:
        // How far the server is: nothing to keep.
        break;
      case 3:
        throw GitFormatException(
          utf8.decode(line.sublist(1), allowMalformed: true).trim(),
        );
      default:
        final text = utf8.decode(line, allowMalformed: true);
        if (text.startsWith('ERR ')) {
          throw GitFormatException(text.substring(4).trim());
        }
      // "NAK", "shallow <commit>": nothing to keep.
    }
  }
  if (pack.isEmpty) {
    throw const GitFormatException('The server sent no files');
  }
  return pack.takeBytes();
}

/// A commit, a folder or a file of a repository.
typedef GitObject = ({String type, Uint8List data});

const _typeNames = {1: 'commit', 2: 'tree', 3: 'blob', 4: 'tag'};

/// The name git gives an object: the SHA-1 of its kind, its length and
/// its bytes.
String gitObjectId(String type, Uint8List data) => sha1.convert([
  ...ascii.encode('$type ${data.length}'),
  0,
  ...data,
]).toString();

/// Every object of the packed file [pack], by its name. An object stored
/// as its difference from another is made whole.
Map<String, GitObject> readPack(Uint8List pack) {
  if (pack.length < 12 || ascii.decode(pack.sublist(0, 4)) != 'PACK') {
    throw const GitFormatException('Not a packed file of git');
  }
  final head = ByteData.sublistView(pack);
  final version = head.getUint32(4);
  if (version != 2 && version != 3) {
    throw GitFormatException('A packed file of version $version');
  }
  final count = head.getUint32(8);

  // Each entry as it lies in the file: whole, or a difference with where
  // its base is.
  final whole = <int, GitObject>{};
  final deltas = <({int at, Uint8List delta, int? baseAt, String? baseId})>[];
  final ids = <String, int>{};
  var at = 12;
  for (var n = 0; n < count; n++) {
    final start = at;
    var byte = pack[at++];
    final type = (byte >> 4) & 7;
    while (byte & 0x80 != 0) {
      byte = pack[at++];
    }
    int? baseAt;
    String? baseId;
    if (type == 6) {
      // How far back the base lies.
      byte = pack[at++];
      var back = byte & 0x7f;
      while (byte & 0x80 != 0) {
        byte = pack[at++];
        back = ((back + 1) << 7) | (byte & 0x7f);
      }
      baseAt = start - back;
    } else if (type == 7) {
      baseId = _hex(pack, at, 20);
      at += 20;
    }
    final (data, used) = _inflated(pack, at);
    at += used;
    if (type == 6 || type == 7) {
      deltas.add((at: start, delta: data, baseAt: baseAt, baseId: baseId));
    } else {
      final name = _typeNames[type];
      if (name == null) {
        throw GitFormatException('An object of an unknown kind ($type)');
      }
      whole[start] = (type: name, data: data);
      ids[gitObjectId(name, data)] = start;
    }
  }

  // The differences, each once its base is whole: a base may itself be a
  // difference further on in the list.
  var waiting = deltas;
  while (waiting.isNotEmpty) {
    final next = <({int at, Uint8List delta, int? baseAt, String? baseId})>[];
    for (final entry in waiting) {
      final baseAt = entry.baseAt ?? ids[entry.baseId];
      final base = baseAt == null ? null : whole[baseAt];
      if (base == null) {
        next.add(entry);
        continue;
      }
      final data = _applyDelta(base.data, entry.delta);
      whole[entry.at] = (type: base.type, data: data);
      ids[gitObjectId(base.type, data)] = entry.at;
    }
    if (next.length == waiting.length) {
      throw const GitFormatException(
        'The packed file refers to objects it does not hold',
      );
    }
    waiting = next;
  }
  return {for (final MapEntry(:key, :value) in ids.entries) key: whole[value]!};
}

String _hex(Uint8List bytes, int at, int length) => [
  for (var i = at; i < at + length; i++)
    bytes[i].toRadixString(16).padLeft(2, '0'),
].join();

// The zlib stream at [at]: what it unpacks to and how many bytes of the
// file it took.
(Uint8List, int) _inflated(Uint8List pack, int at) {
  // Two bytes of header, the deflated data, four of checksum.
  final input = InputMemoryStream(Uint8List.sublistView(pack, at + 2));
  final inflate = Inflate.stream(input);
  final data = inflate.getBytes();
  return (data, 2 + input.position + 4);
}

Uint8List _applyDelta(Uint8List base, Uint8List delta) {
  var at = 0;
  int size() {
    var value = 0;
    var shift = 0;
    int byte;
    do {
      byte = delta[at++];
      value |= (byte & 0x7f) << shift;
      shift += 7;
    } while (byte & 0x80 != 0);
    return value;
  }

  final baseSize = size();
  if (baseSize != base.length) {
    throw const GitFormatException('A difference does not fit its base');
  }
  final out = Uint8List(size());
  var to = 0;
  while (at < delta.length) {
    final op = delta[at++];
    if (op & 0x80 != 0) {
      // A stretch of the base.
      var from = 0;
      var length = 0;
      for (var i = 0; i < 4; i++) {
        if (op & (1 << i) != 0) {
          from |= delta[at++] << (8 * i);
        }
      }
      for (var i = 0; i < 3; i++) {
        if (op & (0x10 << i) != 0) {
          length |= delta[at++] << (8 * i);
        }
      }
      if (length == 0) {
        length = 0x10000;
      }
      out.setRange(to, to + length, base, from);
      to += length;
    } else if (op != 0) {
      // Bytes of its own.
      out.setRange(to, to + op, delta, at);
      at += op;
      to += op;
    } else {
      throw const GitFormatException('A difference with an unknown step');
    }
  }
  if (to != out.length) {
    throw const GitFormatException('A difference of the wrong length');
  }
  return out;
}

/// The files of the commit [commit] among [objects], each by its path
/// with `/` between the folders.
Map<String, Uint8List> filesOfCommit(
  Map<String, GitObject> objects,
  String commit,
) {
  final found = objects[commit];
  if (found == null || found.type != 'commit') {
    throw const GitFormatException("The branch's newest state did not come");
  }
  final text = utf8.decode(found.data, allowMalformed: true);
  final tree = RegExp(
    r'^tree ([0-9a-f]{40})$',
    multiLine: true,
  ).firstMatch(text)?.group(1);
  if (tree == null) {
    throw const GitFormatException('A commit without its folder');
  }
  final files = <String, Uint8List>{};
  void walk(String id, String prefix) {
    final folder = objects[id];
    if (folder == null || folder.type != 'tree') {
      throw GitFormatException('The folder "$prefix" did not come');
    }
    final data = folder.data;
    var at = 0;
    while (at < data.length) {
      final space = data.indexOf(0x20, at);
      final zero = data.indexOf(0, space);
      if (space < 0 || zero < 0 || zero + 20 > data.length) {
        throw const GitFormatException('A folder that does not read');
      }
      final mode = ascii.decode(data.sublist(at, space));
      final name = utf8.decode(
        data.sublist(space + 1, zero),
        allowMalformed: true,
      );
      final child = _hex(data, zero + 1, 20);
      at = zero + 21;
      if (mode == '40000' || mode == '040000') {
        walk(child, '$prefix$name/');
      } else {
        final file = objects[child];
        if (file != null && file.type == 'blob') {
          files['$prefix$name'] = file.data;
        }
      }
    }
  }

  walk(tree, '');
  return files;
}
