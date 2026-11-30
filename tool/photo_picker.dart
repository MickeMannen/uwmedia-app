// A small picker for comparing versions of the same photo in the browser
// (owner, 2026-11-29: marking the colour study's sheets by hand took too
// long). Runs on Windows, macOS and Linux with the Dart SDK alone:
//
//   dart run tool/photo_picker.dart [folder] [--port 8717] [--no-open]
//
// The folder may be flat, every version of every photo in it (jpg, png
// or webp): the files are sorted into photos by their names when the
// folder is opened, and nothing in the folder is moved or renamed. A
// photo is the camera's name in the file name, letters and then three
// digits or more ("DSC09488", "IMG_1234"); what else the name says is
// the version ("DSC09488_punchy.jpg" and "punchy-DSC09488.jpg" are
// "punchy" of DSC09488, "DSC09488.jpg" is its "original"). A folder may
// also hold one subfolder a photo, with one image a version in it; a
// version is then its file name without a leading number
// ("03_punchy.jpg" is "punchy"). Without a folder the page asks for one.
//
// What is chosen is saved at once to `choices.json` in the folder:
//
//   {"folder": "...", "saved": "...", "choices": {"<photo>":
//     {"chosen": ["<version>", ...], "files": ["<file>", ...],
//      "none": false, "note": "..."}}}
//
// More than one version of a photo may be chosen; "none" says that none
// of them is good. Versions of a photo that are the same picture, byte
// for byte, are shown as one ("auto = warm calm"), and choosing it
// chooses them all.
//
// The server listens on this computer only and serves nothing but the
// images it listed.
import 'dart:convert';
import 'dart:io';

const _imageEndings = ['.jpg', '.jpeg', '.png', '.webp'];
const _choicesName = 'choices.json';

class _Photo {
  _Photo(this.name, this.files, {this.sub});
  final String name;
  final List<String> files;

  /// The subfolder the files are in; null when they lie in the folder.
  final String? sub;

  /// The versions that are the same picture, byte for byte, as one: the
  /// first of them to the rest. Set when the folder is opened.
  Map<String, List<String>> same = {};

  /// The files shown: one of each picture.
  Iterable<String> get shown => same.isEmpty ? files : same.keys;

  /// [chosen] with every file that is the same picture as one of them, in
  /// the photo's own order.
  List<String> withSame(Iterable<String> chosen) {
    final all = <String>{};
    for (final first in shown) {
      final group = [first, ...?same[first]];
      if (group.any(chosen.contains)) all.addAll(group);
    }
    return [
      for (final f in files)
        if (all.contains(f)) f,
    ];
  }

  /// What a shown file is called: its own version and those the same as it.
  String shownLabelOf(String file) =>
      [file, ...?same[file]].map(labelOf).join(' = ');

  void findSame(String Function(String file) pathOf) {
    final bytes = <String, List<int>>{};
    same = {};
    for (final f in files) {
      final data = File(pathOf(f)).readAsBytesSync();
      final first = same.keys.where((k) {
        final other = bytes[k]!;
        if (other.length != data.length) return false;
        for (var i = 0; i < data.length; i++) {
          if (other[i] != data[i]) return false;
        }
        return true;
      }).firstOrNull;
      if (first == null) {
        same[f] = [];
        bytes[f] = data;
      } else {
        same[first]!.add(f);
      }
    }
  }

  String labelOf(String file) {
    if (sub != null) return _labelOf(file);
    final rest = _stemOf(file)
        .replaceFirst(name, ' ')
        .replaceAll(RegExp(r'^[\s_.-]+|[\s_.-]+$'), '')
        .replaceAll(RegExp(r'[\s_]+'), ' ');
    return rest.isEmpty ? 'original' : rest;
  }
}

String _stemOf(String file) {
  final dot = file.lastIndexOf('.');
  return dot > 0 ? file.substring(0, dot) : file;
}

/// The photo a file of a flat folder belongs to: the camera's name in it,
/// or the name up to its first separator when it has none.
String _photoOf(String file) {
  final stem = _stemOf(file);
  final camera = RegExp(r'[A-Za-z]*_?\d{3,}').firstMatch(stem);
  if (camera != null) return camera[0]!;
  return stem
      .split(RegExp(r'[\s_-]+'))
      .firstWhere((part) => part.isNotEmpty, orElse: () => stem);
}

String _labelOf(String file) {
  return _stemOf(file).replaceFirst(RegExp(r'^\d+[_ -]+'), '');
}

/// Names with numbers in them in the order a person expects.
int _natural(String a, String b) {
  final parts = RegExp(r'\d+|\D+');
  final x = parts.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = parts.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final n = int.tryParse(x[i]), m = int.tryParse(y[i]);
    final c = n != null && m != null ? n.compareTo(m) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

String _nameOf(FileSystemEntity e) =>
    e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);

bool _isImage(String name) =>
    !name.startsWith('.') &&
    _imageEndings.any((e) => name.toLowerCase().endsWith(e));

class _Picker {
  Directory? folder;
  List<_Photo> photos = [];
  Map<String, Object?> choices = {};

  /// Null when [path] was taken, else what is wrong with it.
  String? open(String path) {
    final dir = Directory(path.trim());
    if (!dir.existsSync()) return 'No such folder: ${dir.path}';
    final found = <_Photo>[];
    for (final sub in dir.listSync().whereType<Directory>()) {
      final files = [
        for (final f in sub.listSync().whereType<File>())
          if (_isImage(_nameOf(f))) _nameOf(f),
      ]..sort(_natural);
      if (files.isNotEmpty) {
        found.add(_Photo(_nameOf(sub), files, sub: _nameOf(sub)));
      }
    }
    // The images lying in the folder itself, sorted into photos by name.
    final flat = <String, List<String>>{};
    for (final f in dir.listSync().whereType<File>()) {
      final name = _nameOf(f);
      if (_isImage(name)) flat.putIfAbsent(_photoOf(name), () => []).add(name);
    }
    for (final e in flat.entries) {
      if (found.every((p) => p.name != e.key)) {
        final photo = _Photo(e.key, e.value);
        // The original first, then the versions by name.
        int rank(String f) => photo.labelOf(f) == 'original' ? 0 : 1;
        e.value.sort((a, b) {
          final c = rank(a).compareTo(rank(b));
          return c != 0 ? c : _natural(photo.labelOf(a), photo.labelOf(b));
        });
        found.add(photo);
      }
    }
    if (found.isEmpty) {
      return 'No images in ${dir.path} (jpg, png or webp).';
    }
    found.sort((a, b) => _natural(a.name, b.name));
    folder = dir.absolute;
    photos = found;
    for (final p in found) {
      p.findSame(
        (f) => p.sub == null
            ? '${folder!.path}/$f'
            : '${folder!.path}/${p.sub}/$f',
      );
    }
    choices = {};
    final saved = File('${folder!.path}/$_choicesName');
    if (saved.existsSync()) {
      try {
        final read = jsonDecode(saved.readAsStringSync());
        if (read is Map && read['choices'] is Map) {
          choices = (read['choices'] as Map).cast<String, Object?>();
        }
      } on FormatException {
        // An unreadable list is kept beside the new one, not lost.
        saved.copySync('${saved.path}.unreadable');
      }
    }
    return null;
  }

  void choose(
    String photo,
    List<String> files, {
    required bool none,
    String? note,
  }) {
    final known = photos.where((p) => p.name == photo).firstOrNull;
    if (known == null || folder == null) return;
    // In the photo's own order, whatever order they were clicked in.
    // A picture that several versions make is chosen for all of them,
    // and by the one that is shown alone: the page's list holds the
    // others too, and they must not keep the picture chosen when it is
    // clicked off.
    final shown = known.shown.toSet();
    final chosen = known.withSame(files.where(shown.contains));
    final text = (note ?? '').trim();
    if (chosen.isEmpty && !none && text.isEmpty) {
      choices.remove(photo);
    } else {
      choices[photo] = {
        'chosen': [for (final f in chosen) known.labelOf(f)],
        'files': chosen,
        'none': none && chosen.isEmpty,
        'note': text,
      };
    }
    final out = File('${folder!.path}/$_choicesName');
    final tmp = File('${out.path}.tmp')
      ..writeAsStringSync(
        const JsonEncoder.withIndent(' ').convert({
          'folder': folder!.path,
          'saved': DateTime.now().toIso8601String(),
          'choices': {
            for (final p in photos)
              if (choices.containsKey(p.name)) p.name: choices[p.name],
          },
        }),
      );
    tmp.renameSync(out.path);
  }

  Map<String, Object?> state() => {
    'folder': folder?.path,
    'photos': [
      for (final p in photos)
        {
          'name': p.name,
          'images': [
            for (final f in p.shown) {'file': f, 'label': p.shownLabelOf(f)},
          ],
        },
    ],
    // A choice saved for one of several versions that are the same
    // picture shows on the one that stands for them.
    'choices': {
      for (final p in photos)
        if (choices[p.name] case final Map<Object?, Object?> c)
          p.name: {
            ...c,
            'files': p.withSame([
              for (final f in (c['files'] as List?) ?? const <Object?>[]) '$f',
            ]),
          },
    },
  };

  File? image(String photo, String file) {
    final known = photos.where((p) => p.name == photo).firstOrNull;
    if (known == null || !known.files.contains(file)) return null;
    return File(
      known.sub == null
          ? '${folder!.path}/$file'
          : '${folder!.path}/${known.sub}/$file',
    );
  }
}

Future<void> main(List<String> args) async {
  var port = 8717;
  var openBrowser = true;
  String? path;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--port' && i + 1 < args.length) {
      port = int.parse(args[++i]);
    } else if (args[i] == '--no-open') {
      openBrowser = false;
    } else {
      path = args[i];
    }
  }
  final picker = _Picker();
  if (path != null) {
    final problem = picker.open(path);
    if (problem != null) stderr.writeln(problem);
  }
  HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  } on SocketException {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  }
  final url = 'http://localhost:${server.port}/';
  stdout.writeln('Photo picker at $url (Ctrl+C stops it)');
  if (openBrowser) {
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', url]);
    } else {
      await Process.start(Platform.isMacOS ? 'open' : 'xdg-open', [url]);
    }
  }
  await for (final request in server) {
    try {
      await _serve(picker, request);
    } on Object catch (e) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.write('$e');
    }
    await request.response.close();
  }
}

Future<void> _serve(_Picker picker, HttpRequest request) async {
  // Closed by the caller, after an error too.
  // ignore: close_sinks
  final response = request.response;
  final segments = request.uri.pathSegments;
  void json(Object? value) {
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(value));
  }

  Future<Map<String, Object?>> body() async =>
      (jsonDecode(await utf8.decoder.bind(request).join()) as Map)
          .cast<String, Object?>();

  // A page of another site must not be able to post here.
  final origin = request.headers.value('origin');
  if (request.method == 'POST' &&
      origin != null &&
      Uri.parse(origin).host != 'localhost' &&
      Uri.parse(origin).host != '127.0.0.1') {
    response.statusCode = HttpStatus.forbidden;
    return;
  }
  if (request.uri.path == '/') {
    response.headers.contentType = ContentType.html;
    response.write(_page);
  } else if (request.uri.path == '/api/state') {
    json(picker.state());
  } else if (request.uri.path == '/api/folder' && request.method == 'POST') {
    final problem = picker.open('${(await body())['path'] ?? ''}');
    json({'problem': problem, ...picker.state()});
  } else if (request.uri.path == '/api/choose' && request.method == 'POST') {
    final b = await body();
    picker.choose(
      '${b['photo']}',
      [for (final f in (b['files'] as List?) ?? const <Object?>[]) '$f'],
      none: b['none'] == true,
      note: b['note'] as String?,
    );
    json({'choices': picker.choices});
  } else if (segments.length == 3 && segments[0] == 'img') {
    final file = picker.image(segments[1], segments[2]);
    if (file == null || !file.existsSync()) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final name = segments[2].toLowerCase();
    response.headers.contentType = name.endsWith('.png')
        ? ContentType('image', 'png')
        : name.endsWith('.webp')
        ? ContentType('image', 'webp')
        : ContentType('image', 'jpeg');
    response.headers.set('Cache-Control', 'no-cache');
    await response.addStream(file.openRead());
  } else {
    response.statusCode = HttpStatus.notFound;
  }
}

const _page = r'''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Photo picker</title>
<style>
  /* A neutral grey around the pictures: a coloured or a white page
     changes how their colours are seen. */
  html, body { margin: 0; height: 100%; background: #2a2a2a; color: #ddd;
    font: 14px system-ui, sans-serif; }
  body { display: flex; flex-direction: column; }
  header { display: flex; flex-wrap: wrap; gap: 8px; align-items: center;
    padding: 8px 12px; background: #1e1e1e; }
  header b { font-size: 16px; }
  button, input { font: inherit; color: #ddd; background: #3a3a3a;
    border: 1px solid #555; border-radius: 4px; padding: 4px 10px; }
  button:hover { background: #484848; }
  button.on { background: #6b6b6b; border-color: #aaa; }
  #note { flex: 1; min-width: 160px; }
  #count { color: #aaa; }
  #grid { flex: 1; display: grid; gap: 6px; padding: 6px;
    justify-content: center; align-content: center; overflow: auto; }
  .cell { position: relative; border: 3px solid transparent;
    cursor: pointer; background: #222; display: flex;
    flex-direction: column; }
  .cell img { display: block; width: 100%; flex: 1; min-height: 0;
    object-fit: contain; }
  .cell span { text-align: center; padding: 2px 0; height: 18px;
    overflow: hidden; }
  .cell.chosen { border-color: #fff; }
  .cell.chosen span { background: #fff; color: #000; font-weight: 600; }
  .zoom { position: absolute; right: 4px; top: 4px; padding: 0 6px;
    opacity: 0; }
  .cell:hover .zoom { opacity: .85; }
  #big { position: fixed; inset: 0; background: #2a2a2a; display: none;
    flex-direction: column; }
  #big.open { display: flex; }
  #big img { flex: 1; min-height: 0; object-fit: contain; }
  #bigbar { display: flex; gap: 12px; align-items: center;
    padding: 8px 12px; background: #1e1e1e; }
  #biglabel { font-size: 18px; font-weight: 600; min-width: 220px; }
  #ask { margin: auto; max-width: 640px; padding: 24px; }
  #ask input { width: 100%; box-sizing: border-box; margin: 8px 0; }
  #problem { color: #f0b070; }
  kbd { background: #444; border-radius: 3px; padding: 0 4px; }
  .help { color: #999; }
</style>
</head>
<body>
<header id="bar" hidden>
  <button id="prev" title="Left arrow">&larr;</button>
  <b id="name"></b>
  <button id="next" title="Right arrow">&rarr;</button>
  <span id="count"></span>
  <button id="todo">Next not chosen</button>
  <button id="none" title="None of the versions is good">None is good</button>
  <button id="names" title="Judge without knowing which is which">Hide names</button>
  <input id="note" placeholder="Note for this photo (optional)">
  <button id="other">Folder&hellip;</button>
</header>
<div id="grid" hidden></div>
<div id="ask" hidden>
  <h2>Photo picker</h2>
  <p>The folder with the images. Every version of every photo may lie
     in it together: they are sorted into photos by their file names
     (DSC09488_punchy.jpg is "punchy" of DSC09488), and nothing in the
     folder is moved.</p>
  <input id="path" placeholder="/path/to/folder or C:\path\to\folder">
  <button id="openpath">Open</button>
  <p id="problem"></p>
  <p class="help">Click a version to choose it (again to take the choice
    back); more than one may be chosen. <kbd>&larr;</kbd> <kbd>&rarr;</kbd> change photo.
    <kbd>Space</kbd> or the corner button shows a version large; there
    <kbd>&larr;</kbd> <kbd>&rarr;</kbd> flip between the versions in
    place, <kbd>&uarr;</kbd> <kbd>&darr;</kbd> change photo,
    <kbd>Enter</kbd> chooses and <kbd>Esc</kbd> goes back. Every choice
    is saved at once to choices.json in the folder.</p>
</div>
<div id="big">
  <div id="bigbar">
    <span id="biglabel"></span>
    <button id="bigchoose">Choose or take back (Enter)</button>
    <span class="help">&larr; &rarr; version &nbsp; &uarr; &darr; photo
      &nbsp; Esc back</span>
  </div>
  <img id="bigimg" alt="">
</div>
<script>
const $ = (id) => document.getElementById(id);
let state = {folder: null, photos: [], choices: {}};
let at = 0, bigAt = 0, hideNames = false, order = [];

const photo = () => state.photos[at];
const choiceOf = (p) => state.choices[p.name] || {};
const filesOf = (p) => choiceOf(p).files || [];
const isDone = (p) => filesOf(p).length > 0 || choiceOf(p).none === true;
const src = (p, im) =>
  '/img/' + encodeURIComponent(p.name) + '/' + encodeURIComponent(im.file);
const labelOf = (i) => hideNames
  ? String.fromCharCode(65 + i) : photo().images[order[i]].label;

async function post(path, body) {
  const r = await fetch(path, {method: 'POST', body: JSON.stringify(body)});
  return r.json();
}

// With the names hidden the versions are in an order of the photo's own,
// the same each time it is shown.
function orderOf(p) {
  const idx = p.images.map((_, i) => i);
  if (!hideNames) return idx;
  let seed = 7;
  for (const c of p.name) seed = (seed * 31 + c.charCodeAt(0)) >>> 0;
  for (let i = idx.length - 1; i > 0; i--) {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    const j = seed % (i + 1);
    [idx[i], idx[j]] = [idx[j], idx[i]];
  }
  return idx;
}

function layout(aspect) {
  const grid = $('grid'), n = photo().images.length;
  const W = grid.clientWidth - 12, H = grid.clientHeight - 12;
  let best = {w: 0, cols: 1};
  for (let cols = 1; cols <= n; cols++) {
    const rows = Math.ceil(n / cols);
    const w = Math.min(W / cols - 12, (H / rows - 36) * aspect);
    if (w > best.w) best = {w, cols};
  }
  grid.style.gridTemplateColumns =
    'repeat(' + best.cols + ', ' + Math.floor(best.w) + 'px)';
  for (const c of grid.children) {
    c.style.height = Math.floor(best.w / aspect + 28) + 'px';
  }
}

function show() {
  const has = state.photos.length > 0;
  $('bar').hidden = $('grid').hidden = !has;
  $('ask').hidden = has;
  if (!has) return;
  at = Math.max(0, Math.min(at, state.photos.length - 1));
  const p = photo(), choice = choiceOf(p);
  order = orderOf(p);
  $('name').textContent = p.name;
  const done = state.photos.filter(isDone).length;
  $('count').textContent = (at + 1) + ' of ' + state.photos.length +
    ' \u00b7 ' + done + ' chosen';
  $('none').classList.toggle('on', choice.none === true);
  $('names').classList.toggle('on', hideNames);
  if (document.activeElement !== $('note')) $('note').value = choice.note || '';
  const grid = $('grid');
  grid.replaceChildren();
  order.forEach((k, i) => {
    const im = p.images[k];
    const cell = document.createElement('div');
    cell.className =
      'cell' + (filesOf(p).includes(im.file) ? ' chosen' : '');
    const img = document.createElement('img');
    img.src = src(p, im);
    if (i === 0) {
      img.onload = () => layout(img.naturalWidth / img.naturalHeight);
    }
    const label = document.createElement('span');
    label.textContent = labelOf(i);
    const zoom = document.createElement('button');
    zoom.className = 'zoom';
    zoom.textContent = 'Large';
    zoom.onclick = (e) => { e.stopPropagation(); openBig(i); };
    cell.onclick = () => toggle(im.file);
    cell.ondblclick = () => openBig(i);
    cell.append(img, label, zoom);
    grid.append(cell);
  });
  layout(1.5);
  if ($('big').classList.contains('open')) showBig();
}

async function choose(files, none) {
  const p = photo();
  const r = await post('/api/choose',
    {photo: p.name, files, none: !!none, note: $('note').value});
  state.choices = r.choices;
  show();
}

const toggle = (file) => {
  const now = filesOf(photo());
  choose(now.includes(file)
    ? now.filter((f) => f !== file) : [...now, file]);
};

function go(step) {
  at = (at + step + state.photos.length) % state.photos.length;
  show();
}

function openBig(i) {
  bigAt = i;
  $('big').classList.add('open');
  showBig();
}

function showBig() {
  const p = photo();
  bigAt = (bigAt + order.length) % order.length;
  const im = p.images[order[bigAt]];
  $('bigimg').src = src(p, im);
  const chosen = filesOf(p).includes(im.file);
  $('biglabel').textContent = p.name + ' \u00b7 ' + labelOf(bigAt) +
    (chosen ? ' \u2713 chosen' : '');
}

$('prev').onclick = () => go(-1);
$('next').onclick = () => go(1);
$('todo').onclick = () => {
  for (let i = 1; i <= state.photos.length; i++) {
    const k = (at + i) % state.photos.length;
    if (!isDone(state.photos[k])) { at = k; break; }
  }
  show();
};
$('none').onclick = () => choose([], choiceOf(photo()).none !== true);
$('names').onclick = () => { hideNames = !hideNames; show(); };
$('note').onchange = () => {
  choose(filesOf(photo()), choiceOf(photo()).none === true);
};
$('other').onclick = () => {
  $('path').value = state.folder || '';
  state.photos = [];
  show();
};
$('bigchoose').onclick = () => toggle(photo().images[order[bigAt]].file);
$('bigimg').onclick = () => $('big').classList.remove('open');
$('openpath').onclick = async () => {
  const r = await post('/api/folder', {path: $('path').value});
  $('problem').textContent = r.problem || '';
  if (!r.problem) { state = r; at = 0; show(); }
};
$('path').onkeydown = (e) => { if (e.key === 'Enter') $('openpath').click(); };

document.onkeydown = (e) => {
  if (e.target.tagName === 'INPUT') {
    if (e.key === 'Enter' || e.key === 'Escape') e.target.blur();
    return;
  }
  if (!state.photos.length) return;
  const big = $('big').classList.contains('open');
  const keys = {
    ArrowLeft: () => big ? (bigAt--, showBig()) : go(-1),
    ArrowRight: () => big ? (bigAt++, showBig()) : go(1),
    ArrowUp: () => go(-1),
    ArrowDown: () => go(1),
    Enter: () => { if (big) $('bigchoose').click(); },
    Escape: () => $('big').classList.remove('open'),
    ' ': () => {
      if (big) { $('big').classList.remove('open'); return; }
      const chosen = order.findIndex(
        (k) => filesOf(photo()).includes(photo().images[k].file));
      openBig(Math.max(0, chosen));
    },
  };
  if (keys[e.key]) { e.preventDefault(); keys[e.key](); }
};
window.onresize = () => { if (state.photos.length) show(); };

fetch('/api/state').then((r) => r.json()).then((s) => { state = s; show(); });
</script>
</body>
</html>
''';
