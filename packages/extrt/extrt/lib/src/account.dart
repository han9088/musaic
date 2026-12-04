import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:extrt_sdk/configuration.dart';
import 'network.dart';
import 'cookie_account.dart';

abstract interface class ExtensionSessionStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

typedef OpenAuthorization =
    Future<Uri> Function(Uri authorization, Uri redirect);

class _Tokens {
  const _Tokens(this.access, this.refresh, this.expires);
  final String access;
  final String? refresh;
  final int? expires;
  factory _Tokens.parse(Map data, {String? previousRefresh}) {
    final token = data['access_token'],
        type = data['token_type'],
        refresh = data['refresh_token'],
        seconds = data['expires_in'];
    if (token is! String ||
        !validHeaderToken(token) ||
        !_bearer.hasMatch(token) ||
        type is! String ||
        type.toLowerCase() != 'bearer' ||
        refresh != null && (refresh is! String || refresh.isEmpty) ||
        seconds != null && (seconds is! int || seconds <= 0)) {
      throw const FormatException('Invalid OAuth token response');
    }
    return _Tokens(
      token,
      refresh as String? ?? previousRefresh,
      seconds == null
          ? null
          : DateTime.now().millisecondsSinceEpoch + (seconds as int) * 1000,
    );
  }
  static final _bearer = RegExp(r'^[a-zA-Z0-9._~+/=-]+$');
  static bool validHeaderToken(String value) =>
      value.isNotEmpty &&
      value.length <= 8192 &&
      value.codeUnits.every((code) => code >= 0x21 && code <= 0x7e);
  bool get expiresSoon =>
      expires != null &&
      expires! <=
          DateTime.now().millisecondsSinceEpoch + (refresh == null ? 0 : 15000);
  String encode(String? userId) => jsonEncode({
    'access': access,
    'refresh': refresh,
    'expires': expires,
    'userId': ?userId,
  });
}

class _StoredSession {
  _Tokens? tokens;
  String? userId;
  int revision = 0, handles = 0;
  Future<void> writes = Future.value();
  Future<void>? loading;
  Future<_Tokens>? refreshing;
  int? refreshingRevision;

  Future<void> restore(ExtensionSessionStore store, String key) async {
    final raw = await store.read(key);
    if (raw == null) return;
    final data = jsonDecode(raw) as Map;
    final token = _Tokens(
      data['access'] as String,
      data['refresh'] as String?,
      data['expires'] as int?,
    );
    if (!_Tokens.validHeaderToken(token.access))
      throw const FormatException('Invalid stored session');
    if (token.refresh == null &&
        token.expires != null &&
        token.expires! <= DateTime.now().millisecondsSinceEpoch) {
      await store.write(key, null);
      return;
    }
    tokens = token;
    userId = data['userId'] as String?;
  }
}

/// Bound to a single signed source, client, issuer and API audience.
abstract interface class ExtensionAccount {
  String get sourceId;
  ExtensionAccountConfig get config;
  bool get signedIn;

  /// Host-only namespace derived from the signed account configuration.
  String get storageKey;
  int get revision;
  String? get userId;
  Future<void> bindUser(String id, int revision);
  Future<void> signIn({ExtensionNetwork? network});
  Future<void> signInWithToken(String token);
  Future<NetworkReply> request(
    ExtensionNetwork network,
    String method,
    String target,
  );
  Future<void> signOut();
  void close();
  static Future<ExtensionAccount> open(
    String sourceId,
    ExtensionAccountConfig config,
    ExtensionSessionStore store,
    OpenAuthorization browser, {
    required Uri redirectUri,
    AccountTransport? transport,
    CookieLogin? cookieLogin,
  }) {
    if (config is CookieAccountConfig) {
      return CookieExtensionAccount.open(sourceId, config, store, cookieLogin);
    }
    return _TokenAccount.open(
      sourceId,
      config,
      store,
      browser,
      redirectUri: redirectUri,
      transport: transport,
    );
  }
}

class _TokenAccount implements ExtensionAccount {
  _TokenAccount._(
    this.sourceId,
    this.config,
    this.store,
    this.openBrowser,
    this.redirectUri,
    AccountTransport? transport,
  ) : _tokenNetwork = config is TokenAccountConfig
          ? null
          : (ExtensionNetwork([
              NetworkPermission(
                origin: Uri.parse(config.tokenEndpoint).origin,
                methods: [HttpMethod.post],
                paths: [Uri.parse(config.tokenEndpoint).path],
              ),
            ], accountTransport: transport)..grant(0));
  final String sourceId;
  final ExtensionAccountConfig config;
  final ExtensionSessionStore store;
  final OpenAuthorization openBrowser;
  final Uri redirectUri;
  final ExtensionNetwork? _tokenNetwork;
  late final String _key =
      'extension.oauth.$sourceId.${sha256.convert(utf8.encode(jsonEncode([
        config.apiOrigin,
        config.authorizationEndpoint,
        config.tokenEndpoint,
        config.clientId,
        ...config.scopes,
        if (config is TokenAccountConfig) ...[(config as TokenAccountConfig).header, (config as TokenAccountConfig).scheme],
      ])))}';
  // Concurrent hosts for one signed identity share rotation and logout.
  static final _registries = Expando<Map<String, _StoredSession>>();
  late final _sessions = _registries[store] ??= {};
  late final _state = _sessions.putIfAbsent(_key, _StoredSession.new);
  bool _closed = false;
  bool get signedIn => !_closed && _state.tokens != null;
  String get storageKey => _key;
  int get revision => _state.revision;
  String? get userId => signedIn ? _state.userId : null;

  Future<void> bindUser(String id, int revision) => _writeSession(revision, () {
    if (!signedIn || id.isEmpty) throw StateError('Account unavailable');
    return (tokens: _state.tokens, userId: id);
  });

  static Future<ExtensionAccount> open(
    String sourceId,
    ExtensionAccountConfig config,
    ExtensionSessionStore store,
    OpenAuthorization browser, {
    required Uri redirectUri,
    AccountTransport? transport,
  }) async {
    final account = _TokenAccount._(
      sourceId,
      config,
      store,
      browser,
      redirectUri,
      transport,
    );
    final state = account._state;
    state.handles++;
    try {
      await (state.loading ??= state.restore(store, account._key));
      return account;
    } catch (_) {
      account.close();
      rethrow;
    }
  }

  static String _random() {
    final rng = Random.secure();
    return base64UrlEncode(
      List.generate(32, (_) => rng.nextInt(256)),
    ).replaceAll('=', '');
  }

  void _check(int generation) {
    if (_closed || generation != _state.revision)
      throw StateError('Account operation cancelled');
  }

  Future<void> _save(_Tokens? next, int generation, {bool keepUser = false}) =>
      _writeSession(
        generation,
        () => (tokens: next, userId: keepUser ? _state.userId : null),
      );

  Future<void> _writeSession(
    int generation,
    ({_Tokens? tokens, String? userId}) Function() update,
  ) {
    final job = _state.writes.then((_) async {
      if (generation != _state.revision) throw StateError('Account changed');
      final next = update();
      if (next.tokens != null) _check(generation);
      await store.write(_key, next.tokens?.encode(next.userId));
      if (generation != _state.revision) return;
      _state.tokens = next.tokens;
      _state.userId = next.userId;
    });
    _state.writes = job.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return job;
  }

  Future<_Tokens> _exchange(
    Map<String, String> form,
    int generation, {
    String? refresh,
  }) async {
    final reply = await _tokenNetwork!.accountRequest(
      'POST',
      config.tokenEndpoint,
      origin: Uri.parse(config.tokenEndpoint).origin,
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json',
      },
      body: Uri(queryParameters: {...form, 'client_id': config.clientId}).query,
      recheck: () => _check(generation),
    );
    _check(generation);
    if (reply.status != 200) {
      if (refresh != null && reply.status == 400 && _invalidGrant(reply.body))
        await signOut();
      throw StateError('Token exchange failed (HTTP ${reply.status})');
    }
    return _Tokens.parse(
      jsonDecode(reply.body) as Map,
      previousRefresh: refresh,
    );
  }

  bool _invalidGrant(String body) {
    try {
      final data = jsonDecode(body);
      return data is Map && data['error'] == 'invalid_grant';
    } on FormatException {
      return false;
    }
  }

  Future<void> signInWithToken(String token) async {
    _check(_state.revision);
    if (config is! TokenAccountConfig || !_Tokens.validHeaderToken(token)) {
      throw const FormatException('Invalid personal access token');
    }
    await _save(_Tokens(token, null, null), ++_state.revision);
  }

  Future<void> signIn({ExtensionNetwork? network}) async {
    if (config is TokenAccountConfig)
      throw StateError('Personal token required');
    _check(_state.revision);
    final generation = ++_state.revision;
    final verifier = _random(), state = _random();
    final redirect = redirectUri;
    final authorization = Uri.parse(config.authorizationEndpoint).replace(
      queryParameters: {
        'client_id': config.clientId,
        'response_type': 'code',
        'redirect_uri': redirect.toString(),
        'state': state,
        'code_challenge_method': 'S256',
        'code_challenge': base64UrlEncode(
          sha256.convert(ascii.encode(verifier)).bytes,
        ).replaceAll('=', ''),
        if (config.scopes.isNotEmpty) 'scope': config.scopes.join(' '),
      },
    );
    final callback = await openBrowser(authorization, redirect);
    _check(generation);
    final params = callback.queryParametersAll;
    if (callback.scheme != redirect.scheme ||
        callback.authority != redirect.authority ||
        callback.path != redirect.path ||
        callback.hasFragment ||
        params['state']?.singleOrNull != state ||
        params.containsKey('error') ||
        (params['code']?.singleOrNull ?? '').isEmpty)
      throw StateError('Authorization cancelled or callback rejected');
    final tokens = await _exchange({
      'grant_type': 'authorization_code',
      'code': params['code']!.single,
      'redirect_uri': redirect.toString(),
      'code_verifier': verifier,
    }, generation);
    await _save(tokens, generation);
  }

  Future<_Tokens> _refresh(_Tokens old, int generation) async {
    final token = old.refresh;
    if (token == null) {
      await signOut();
      throw StateError('Sign in again');
    }
    final next = await _exchange(
      {'grant_type': 'refresh_token', 'refresh_token': token},
      generation,
      refresh: token,
    );
    await _save(next, generation, keepUser: true);
    return next;
  }

  Future<_Tokens> _renew(_Tokens old, int generation) {
    _check(generation);
    if (!identical(_state.tokens, old)) return Future.value(_state.tokens!);
    final pending = _state.refreshing;
    if (pending != null && _state.refreshingRevision == generation)
      return pending;
    _state.refreshingRevision = generation;
    return _state.refreshing = _refresh(old, generation).whenComplete(() {
      if (_state.refreshingRevision == generation) _state.refreshing = null;
    });
  }

  Future<NetworkReply> request(
    ExtensionNetwork network,
    String method,
    String target,
  ) async {
    final generation = _state.revision;
    _check(generation);
    if (!signedIn || Uri.parse(target).origin != config.apiOrigin)
      throw StateError('Authenticated request unavailable');
    network.requireGrant(method, target);
    var tokens = _state.tokens!;
    if (tokens.expiresSoon) tokens = await _renew(tokens, generation);
    final settings = config;
    final header = settings is TokenAccountConfig
        ? settings.header
        : 'Authorization';
    final scheme = settings is TokenAccountConfig ? settings.scheme : 'Bearer';
    Future<NetworkReply> send(_Tokens current) => network.accountRequest(
      method,
      target,
      origin: config.apiOrigin,
      headers: {
        header: scheme.isEmpty ? current.access : '$scheme ${current.access}',
      },
      recheck: () => _check(generation),
    );
    var result = await send(tokens);
    if (result.status == 401 && settings is TokenAccountConfig) {
      _check(generation);
      if (identical(tokens, _state.tokens)) await signOut();
    } else if (result.status == 401 && (method == 'GET' || method == 'HEAD')) {
      tokens = await _renew(tokens, generation);
      result = await send(tokens);
      if (result.status == 401) {
        _check(generation);
        if (identical(tokens, _state.tokens)) await signOut();
      }
    }
    return result;
  }

  Future<void> signOut() async {
    _check(_state.revision);
    final generation = ++_state.revision;
    final previous = _state.tokens;
    _state.tokens = null;
    try {
      await _save(null, generation);
    } catch (_) {
      if (generation == _state.revision) _state.tokens = previous;
      rethrow;
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _tokenNetwork?.close();
    if (--_state.handles == 0) {
      _state.writes.then((_) {
        if (_state.handles == 0 && identical(_sessions[_key], _state)) {
          _sessions.remove(_key);
          _state.tokens = null;
        }
      });
    }
  }
}
