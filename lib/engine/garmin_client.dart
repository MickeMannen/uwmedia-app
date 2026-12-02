/// Garmin's Personal API over the network (roadmap v0.2.0 A1, spec
/// §10.128): a key exchanged for a token, the dives listed page by page,
/// a dive's original file fetched as a zip. The requests and their
/// answers are `lib/core/garmin/garmin_personal.dart`'s; this sends them.
/// The same on every system.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uwmedia_app/core/garmin/garmin_personal.dart';

/// What came back: the status and the body.
typedef GarminAnswer = ({int status, Uint8List body});

/// Sends one request. The app's is [sendGarminRequest]; a test has its
/// own.
typedef GarminSend = Future<GarminAnswer> Function(GarminRequest request);

/// Something Garmin refused or could not be reached for, in words for the
/// user.
class GarminException implements Exception {
  const GarminException(this.message, {this.status});

  final String message;

  /// The HTTP status behind it; `null` when Garmin was not reached.
  final int? status;

  @override
  String toString() => message;
}

/// [request] sent with the system's HTTP client. Throws a
/// [GarminException] when Garmin cannot be reached within [timeout].
Future<GarminAnswer> sendGarminRequest(
  GarminRequest request, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final sent = await client.openUrl(request.method, request.uri);
    request.headers.forEach(sent.headers.set);
    final response = await sent.close().timeout(timeout);
    final body = BytesBuilder(copy: false);
    await response.forEach(body.add).timeout(timeout * 4);
    return (status: response.statusCode, body: body.takeBytes());
  } on Exception catch (e) {
    throw GarminException(
      'Garmin could not be reached (${e.runtimeType}). Check the network '
      'and try again.',
    );
  } finally {
    client.close(force: true);
  }
}

class GarminClient {
  GarminClient({GarminSend? send, DateTime Function()? now})
    : _send = send ?? sendGarminRequest,
      _now = now ?? DateTime.now;

  final GarminSend _send;
  final DateTime Function() _now;

  // The token of the key used last, and when it runs out.
  String? _key;
  String? _token;
  DateTime? _expires;

  /// A token is asked for again when it has less than this left.
  static const tokenMargin = Duration(hours: 1);

  /// What a refusal means, for the user.
  static GarminException refusal(int status, {required bool forToken}) =>
      switch (status) {
        401 || 403 => GarminException(
          forToken
              ? 'Garmin did not take the key: it may be mistyped, expired '
                    'or revoked. Make a new one in Garmin Connect.'
              : 'Garmin no longer takes the key: it may have expired or '
                    'been revoked. Make a new one in Garmin Connect.',
          status: status,
        ),
        429 => GarminException(
          'Garmin asks to wait: too many requests. Try again in a quarter '
          'of an hour.',
          status: status,
        ),
        >= 500 => GarminException(
          'Garmin has a problem of its own just now (HTTP $status). Try '
          'again later.',
          status: status,
        ),
        _ => GarminException(
          'Garmin answered with an error (HTTP $status).',
          status: status,
        ),
      };

  /// The token for [key]: the one in hand while it has [tokenMargin]
  /// left, else a new one. Throws a [GarminException].
  Future<String> token(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      throw const GarminException('No Garmin key is set.');
    }
    final expires = _expires;
    if (_key == trimmed &&
        _token != null &&
        (expires == null || expires.difference(_now()) > tokenMargin)) {
      return _token!;
    }
    final answer = await _send(garminTokenRequest(trimmed));
    if (answer.status < 200 || answer.status >= 300) {
      throw refusal(answer.status, forToken: true);
    }
    try {
      final read = parseGarminToken(utf8.decode(answer.body));
      _key = trimmed;
      _token = read.token;
      // A token that does not say when it ends is asked for again after
      // Garmin's 24 hours, less the margin.
      _expires = read.expires ?? _now().add(const Duration(hours: 24));
      return read.token;
    } on FormatException {
      throw const GarminException(
        'Garmin answered the key with something that is no token.',
      );
    }
  }

  // An answer's body, or what its status means. A token Garmin no longer
  // takes is forgotten, so that the next call asks for a new one.
  Uint8List _taken(GarminAnswer answer) {
    if (answer.status >= 200 && answer.status < 300) {
      return answer.body;
    }
    if (answer.status == 401) {
      _token = null;
    }
    throw refusal(answer.status, forToken: false);
  }

  /// The account's dives, the newest first: page after page until one
  /// comes short, or until [most] dives are found, or until a page ends
  /// with a dive that began before [back] (the dives of one day are
  /// looked for: the pages older than it are not asked for). Throws a
  /// [GarminException].
  Future<List<GarminDive>> dives(
    String key, {
    int? most,
    DateTime? back,
  }) async {
    final bearer = await token(key);
    final found = <GarminDive>[];
    for (var start = 0; ; start += garminListPage) {
      final body = _taken(
        await _send(garminDivesRequest(bearer, start: start)),
      );
      final ({List<GarminDive> dives, int count}) page;
      try {
        page = parseGarminDives(utf8.decode(body));
      } on FormatException {
        throw const GarminException(
          'Garmin answered with a list the app cannot read.',
        );
      }
      found.addAll(page.dives);
      if (most != null && found.length >= most) {
        return found.sublist(0, most);
      }
      if (page.count < garminListPage) {
        return found;
      }
      final oldest = page.dives.lastOrNull?.start;
      if (back != null && oldest != null && oldest.isBefore(back)) {
        return found;
      }
    }
  }

  /// The original file of dive [id], as the zip Garmin gives. Throws a
  /// [GarminException], also when the answer is empty.
  Future<Uint8List> file(String key, int id) async {
    final body = _taken(await _send(garminFileRequest(await token(key), id)));
    if (body.isEmpty) {
      throw const GarminException('Garmin gave an empty file for this dive.');
    }
    return body;
  }
}
