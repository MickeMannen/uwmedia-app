/// Subsurface's cloud as a place to fetch dives from (spec §10.170;
/// `docs/design/subsurface-cloud.md`): the account's git repository is
/// asked for its newest state over HTTPS, read with the app's own reader
/// of git (`core/git/git_fetch.dart`), and its files are turned into one
/// `.ssrf` document (`core/parsers/subsurface_git.dart`). Read only:
/// nothing is ever sent to the cloud but the two requests, and they
/// carry the account's mail address and password as the server asks for
/// them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:uwmedia_app/core/git/git_fetch.dart';
import 'package:uwmedia_app/core/parsers/subsurface_git.dart';

/// The cloud's servers, as Subsurface has them (`core/git-access.h`):
/// the first that answers is used.
const subsurfaceCloudServers = [
  'https://ssrf-cloud-eu.subsurface-divelog.org',
  'https://ssrf-cloud-us.subsurface-divelog.org',
  'https://cloud.subsurface-divelog.org',
];

/// The name the log of Subsurface's cloud is kept under in the app: a
/// later fetch takes its place.
const subsurfaceCloudLogName = 'Subsurface cloud.ssrf';

/// The names the account is kept under in the system's store for
/// secrets.
const subsurfaceCloudMailSecret = 'subsurface_cloud_mail';
const subsurfaceCloudPasswordSecret = 'subsurface_cloud_password';

/// What went wrong, in words for the user.
class SubsurfaceCloudException implements Exception {
  const SubsurfaceCloudException(this.message, {this.status});

  final String message;
  final int? status;

  @override
  String toString() => message;
}

/// [mail] as the cloud names the account by it: Subsurface keeps its
/// letters and digits and `@ . _ + -` (`sanitize_email`).
String subsurfaceCloudAccount(String mail) => [
  for (final c in mail.trim().split(''))
    if (RegExp(r'[A-Za-z0-9@._+\-]').hasMatch(c)) c,
].join();

/// One request: a GET, or with a [body] a POST.
typedef CloudRequest = ({
  Uri uri,
  Map<String, String> headers,
  Uint8List? body,
});
typedef CloudSend = Future<({int status, Uint8List body})> Function(
  CloudRequest request,
);

/// Sends [request] over the network.
Future<({int status, Uint8List body})> sendCloudRequest(
  CloudRequest request, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final body = request.body;
    final sent = await client.openUrl(
      body == null ? 'GET' : 'POST',
      request.uri,
    );
    // The redirect of a sign-in page is no answer of git's.
    sent.followRedirects = false;
    request.headers.forEach(sent.headers.set);
    if (body != null) {
      sent.add(body);
    }
    final response = await sent.close().timeout(timeout);
    final read = BytesBuilder(copy: false);
    await response.forEach(read.add).timeout(timeout * 10);
    return (status: response.statusCode, body: read.takeBytes());
  } finally {
    client.close(force: true);
  }
}

/// What a fetch brought: the log as a `.ssrf` document, and how many
/// dives' folders it has.
typedef CloudLog = ({String ssrf, int dives});

class SubsurfaceCloud {
  SubsurfaceCloud({CloudSend? send, this.servers = subsurfaceCloudServers})
    : _send = send ?? sendCloudRequest;

  final CloudSend _send;
  final List<String> servers;

  static SubsurfaceCloudException _refusal(int status) => switch (status) {
    401 || 403 => SubsurfaceCloudException(
      "Subsurface's cloud did not take the mail address and the password. "
      'They are the ones of "Cloud storage" in Subsurface.',
      status: status,
    ),
    404 => SubsurfaceCloudException(
      "Subsurface's cloud has no log for this mail address.",
      status: status,
    ),
    >= 500 => SubsurfaceCloudException(
      "Subsurface's cloud has a problem of its own just now (HTTP "
      '$status). Try again later.',
      status: status,
    ),
    _ => SubsurfaceCloudException(
      "Subsurface's cloud answered with an error (HTTP $status).",
      status: status,
    ),
  };

  /// The log of the account [mail] with [password], as it is in the
  /// cloud now. Throws a [SubsurfaceCloudException].
  Future<CloudLog> fetch(String mail, String password) async {
    final account = subsurfaceCloudAccount(mail);
    if (account.isEmpty || !account.contains('@')) {
      throw const SubsurfaceCloudException('No mail address is set.');
    }
    if (password.isEmpty) {
      throw const SubsurfaceCloudException('No password is set.');
    }
    final headers = {
      'Authorization':
          'Basic ${base64.encode(utf8.encode('$account:$password'))}',
      'User-Agent': 'git/2.0 (uwmedia)',
    };
    SubsurfaceCloudException? last;
    for (final server in servers) {
      final repo = '$server/git/${Uri.encodeComponent(account)}';
      try {
        final said = await _send((
          uri: Uri.parse('$repo/info/refs?service=git-upload-pack'),
          headers: headers,
          body: null,
        ));
        if (said.status != 200) {
          final refusal = _refusal(said.status);
          if (said.status >= 500) {
            // Another server may answer.
            last = refusal;
            continue;
          }
          throw refusal;
        }
        final (:refs, :capabilities) = parseRefs(said.body);
        // The account's branch is named by the account; a repository
        // with one branch of another name has that one.
        final heads = {
          for (final MapEntry(:key, :value) in refs.entries)
            if (key.startsWith('refs/heads/')) key: value,
        };
        final commit =
            heads['refs/heads/$account'] ??
            (heads.length == 1 ? heads.values.single : null);
        if (commit == null) {
          if (heads.isEmpty) {
            // An account with nothing saved to it yet.
            return (ssrf: subsurfaceGitToXml(const {}), dives: 0);
          }
          throw const SubsurfaceCloudException(
            "The log was not found in the account of Subsurface's cloud.",
          );
        }
        final packed = await _send((
          uri: Uri.parse('$repo/git-upload-pack'),
          headers: {
            ...headers,
            'Content-Type': 'application/x-git-upload-pack-request',
            'Accept': 'application/x-git-upload-pack-result',
          },
          body: uploadPackRequest(commit, capabilities),
        ));
        if (packed.status != 200) {
          throw _refusal(packed.status);
        }
        final files = filesOfCommit(readPack(packOf(packed.body)), commit);
        return (
          ssrf: subsurfaceGitToXml(files),
          dives: {
            for (final path in files.keys)
              if (path.contains('/') &&
                  diveFolder(path.split('/').reversed.skip(1).first) != null)
                path.substring(0, path.lastIndexOf('/')),
          }.length,
        );
      } on SubsurfaceCloudException {
        rethrow;
      } on GitFormatException catch (e) {
        throw SubsurfaceCloudException(
          "What Subsurface's cloud sent could not be read (${e.message}).",
        );
      } on Exception catch (e) {
        // Not reached: the next server.
        last = SubsurfaceCloudException(
          "Subsurface's cloud could not be reached (${e.runtimeType}). "
          'Check the network and try again.',
        );
      }
    }
    throw last ??
        const SubsurfaceCloudException(
          "Subsurface's cloud could not be reached.",
        );
  }
}
