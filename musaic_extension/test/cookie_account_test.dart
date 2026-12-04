import 'dart:async';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_api/configuration.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:test/test.dart';

class _Store implements ExtensionSessionStore {
  final data = <String, String>{};
  Future<void> Function()? beforeWrite;
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String? value) async {
    await beforeWrite?.call();
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }
}

void main() {
  const origin = 'https://shelf.example.org', me = '$origin/private/me';
  const config = CookieAccountConfig(
    apiOrigin: origin,
    loginPath: '/login',
    sessionPath: '/private/me',
    cookieNames: ['sid', 'optional'],
  );
  const rule = NetworkPermission(
    origin: origin,
    methods: [HttpMethod.get],
    paths: ['/**'],
  );
  late _Store store;
  late ExtensionNetwork net;
  late List<String> seen;
  late Future<NetworkReply> Function(Uri) respond;
  Future<ExtensionAccount> account(
    String id,
    List<String>? Function() credentials,
  ) => ExtensionAccount.open(
    id,
    config,
    store,
    (a, b) => throw StateError('Unexpected OAuth'),
    cookieLogin: (id, cfg) async => credentials(),
  );
  setUp(() {
    store = _Store();
    seen = [];
    respond = (uri) async => const NetworkReply(200, '{}');
    net = ExtensionNetwork(
      [rule],
      accountTransport: (method, uri, headers, body, recheck) async {
        seen.add(headers['Cookie']!);
        return respond(uri);
      },
    );
  });
  tearDown(() => net.close());
  test(
    'signed same-host and split-host cookie declarations round-trip with exact HTTPS endpoints',
    () async {
      ExtensionConfig declaration(CookieAccountConfig account) =>
          ExtensionConfig(
            id: 'cookie_source',
            name: 'Cookie Source',
            version: '1.0.0',
            author: 'Lab',
            entrypoint: 'Source',
            capabilities: [MusicCapability.authentication],
            permissions: [
              const NetworkPermission(
                origin: origin,
                methods: [HttpMethod.get],
                paths: ['/private/**'],
              ),
            ],
            account: account,
          );
      CookieAccountConfig credentials({
        String? loginOrigin,
        String login = '/login',
        String probe = '/private/me',
        List<String> names = const ['.AspNetCore.Cookies'],
      }) => CookieAccountConfig(
        apiOrigin: origin,
        loginOrigin: loginOrigin,
        loginPath: login,
        sessionPath: probe,
        cookieNames: names,
      );
      final key = await Ed25519().newKeyPair();
      Future<Uint8List> package(String? website) => signExtension(
        declaration(credentials(loginOrigin: website)),
        const ArtifactDescriptor('xvc', 107, 'test'),
        Uint8List.fromList([1]),
        key,
      );
      final same = await package(null);
      expect(await package(origin), same);
      const loginHost = 'https://accounts.example.org';
      for (final website in [null, loginHost]) {
        final artifact = await ExtensionArtifact.verify(
          await package(website),
          await key.extractPublicKey(),
        );
        final cfg = artifact.config.account as CookieAccountConfig;
        expect(cfg.apiOrigin, origin);
        expect(cfg.loginOrigin, website ?? origin);
      }
      for (final c in [
        for (final invalid in [
          'http://accounts.example.org',
          'https://*.example.org',
          'https://accounts.example.org:8443',
          'https://accounts.example.org/login',
          'https://listener@accounts.example.org',
        ])
          credentials(loginOrigin: invalid),
        credentials(login: 'https://other.example.org/login'),
        credentials(probe: '/else'),
        credentials(probe: '/private/**'),
        credentials(names: ['sid', 'sid']),
        credentials(names: ['bad;name']),
      ]) {
        expect(() => validateConfig(declaration(c)), throwsFormatException);
      }
    },
  );
  test(
    'same domain, cookie name and paths stay isolated by source across logins and logout',
    () async {
      final a = await account(
        'first',
        () => [
          'sid=A; Secure; HttpOnly; Path=/private; Max-Age=900',
          'optional=extra; Path=/elsewhere',
          'tracking=ignored; Path=/',
          'sid=foreign; Domain=evil.test; Path=/',
        ],
      );
      final b = await account(
        'second',
        () => ['sid=B; Path=/private; Max-Age=900'],
      );
      await expectLater(a.signIn(network: net), throwsStateError);
      expect(seen, isEmpty);
      net.grant(0);
      await a.signIn(network: net);
      expect(b.signedIn, isFalse);
      await b.signIn(network: net);
      await a.bindUser('listener-A', a.revision);
      await b.bindUser('listener-B', b.revision);
      final oldRevision = a.revision;
      await a.request(net, 'GET', me);
      expect(seen, ['sid=A', 'sid=B', 'sid=A']);
      await expectLater(
        a.request(net, 'GET', '$origin/privately'),
        throwsStateError,
      );
      await expectLater(
        a.request(net, 'GET', 'https://different.example.org/private/me'),
        throwsStateError,
      );
      await a.signOut();
      expect(a.signedIn, isFalse);
      expect(a.userId, isNull);
      await expectLater(
        a.bindUser('listener-A', oldRevision),
        throwsStateError,
      );
      expect(b.userId, 'listener-B');
      expect(b.signedIn, isTrue);
      await b.request(net, 'GET', me);
      expect(seen.last, 'sid=B');
      b.close();
      a.close();
      await Future<void>.delayed(Duration.zero);
      final again = await account('second', () => null);
      expect(again.signedIn, isTrue);
      expect(again.userId, 'listener-B');
      await again.request(net, 'GET', me);
      expect(seen.last, 'sid=B');
      again.close();
    },
  );
  test(
    'login origin changes isolate stored sessions and only the API gets credentials',
    () async {
      const loginHost = 'https://accounts.example.org';
      Future<ExtensionAccount> open(String? website) => ExtensionAccount.open(
        'shelf',
        CookieAccountConfig(
          apiOrigin: origin,
          loginOrigin: website,
          loginPath: config.loginPath,
          sessionPath: config.sessionPath,
          cookieNames: config.cookieNames,
        ),
        store,
        (a, b) => throw StateError('Unexpected OAuth'),
        cookieLogin: (id, config) async => [
          'sid=A; Domain=example.org; Secure; Path=/private; Max-Age=900',
        ],
      );
      net.grant(0);
      final implicit = await open(null);
      await implicit.signIn(network: net);
      implicit.close();
      final explicit = await open(origin);
      expect(explicit.signedIn, isTrue);
      explicit.close();
      final split = await open(loginHost);
      addTearDown(split.close);
      expect(split.signedIn, isFalse);
      await split.signIn(network: net);
      final another = await open('https://signin.example.org');
      addTearDown(another.close);
      expect(another.signedIn, isFalse);
      final both = ExtensionNetwork(
        [
          rule,
          const NetworkPermission(
            origin: loginHost,
            methods: [HttpMethod.get],
            paths: ['/**'],
          ),
        ],
        accountTransport: (method, uri, headers, body, check) =>
            throw StateError('transport reached'),
      );
      addTearDown(both.close);
      both.grant(1);
      await expectLater(
        split.request(both, 'GET', '$loginHost/private/me'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'reason',
            'Cookie session unavailable',
          ),
        ),
      );
      await split.signOut();
      final original = await open(null);
      addTearDown(original.close);
      expect(original.signedIn, isTrue);
    },
  );
  test(
    'rotation, deletion and late responses respect current session',
    () async {
      final a = await account(
        'one',
        () => ['sid=old; Path=/private; Max-Age=900'],
      );
      addTearDown(a.close);
      net.grant(0);
      await a.signIn(network: net);
      respond = (uri) async => const NetworkReply(
        200,
        '{}',
        setCookies: ['sid=new; Path=/private; Max-Age=1800'],
      );
      final rotated = await a.request(net, 'GET', me);
      expect(rotated.setCookies, isEmpty);
      await a.request(net, 'GET', me);
      expect(seen.last, 'sid=new');
      final gate = Completer<NetworkReply>();
      final started = Completer<void>();
      respond = (uri) {
        started.complete();
        return gate.future;
      };
      final lateRead = expectLater(a.request(net, 'GET', me), throwsStateError);
      await started.future;
      await a.signOut();
      gate.complete(
        const NetworkReply(
          200,
          '{}',
          setCookies: ['sid=stale; Path=/private; Max-Age=800'],
        ),
      );
      await lateRead;
      expect(store.data, isEmpty);
      respond = (uri) async => const NetworkReply(200, '{}');
      await a.signIn(network: net);
      respond = (uri) async => const NetworkReply(
        200,
        '{}',
        setCookies: ['sid=; Max-Age=0; Path=/private'],
      );
      await a.request(net, 'GET', me);
      expect(a.signedIn, isFalse);
      expect(store.data, isEmpty);
    },
  );
  test(
    'cancel, refused login, redirects and expired service sessions',
    () async {
      net.grant(0);
      List<String>? login;
      final a = await account('one', () => login);
      addTearDown(a.close);
      await a.signIn(network: net);
      expect(a.signedIn, isFalse);
      login = ['sid=secret; Path=/private'];
      respond = (uri) async => const NetworkReply(
        302,
        '',
        location: 'https://elsewhere.example.org',
      );
      await expectLater(a.signIn(network: net), throwsStateError);
      expect(a.signedIn, isFalse);
      respond = (uri) async => const NetworkReply(401, '');
      await expectLater(a.signIn(network: net), throwsStateError);
      expect(store.data, isEmpty);
      respond = (uri) async => const NetworkReply(200, '{}');
      await a.signIn(network: net);
      expect(a.signedIn, isTrue);
      expect(store.data, isEmpty, reason: 'session-only cookies are in memory');
      respond = (uri) async => const NetworkReply(401, '');
      expect((await a.request(net, 'GET', me)).status, 401);
      expect(a.signedIn, isFalse);
    },
  );
  test(
    'new requests wait for queued logout while a rotated keychain write is in flight',
    () async {
      final a = await account(
        'overlap',
        () => ['sid=A; Path=/private; Max-Age=100'],
      );
      addTearDown(a.close);
      net.grant(0);
      await a.signIn(network: net);
      final started = Completer<void>(), unblock = Completer<void>();
      store.beforeWrite = () async {
        if (!started.isCompleted) {
          started.complete();
          await unblock.future;
        }
      };
      respond = (uri) async => const NetworkReply(
        200,
        '{}',
        setCookies: [
          'sid=B; Path=/private; Max-Age=200',
          'sid=bad value; Path=/private',
          'unrelated=junk',
        ],
      );
      final rotating = expectLater(a.request(net, 'GET', me), throwsStateError);
      await started.future;
      final logout = a.signOut();
      final denied = expectLater(a.request(net, 'GET', me), throwsStateError);
      unblock.complete();
      await Future.wait([rotating, logout, denied]);
      expect(seen, ['sid=A', 'sid=A']);
      expect(store.data, isEmpty);
    },
  );
  test(
    'a late response for the older session cannot reverse cookie rotation',
    () async {
      final a = await account(
        'rotation',
        () => ['sid=A; Path=/private; Max-Age=900'],
      );
      addTearDown(a.close);
      net.grant(0);
      await a.signIn(network: net);
      final slow = Completer<NetworkReply>(), started = Completer<void>();
      respond = (uri) async {
        if (uri.query == 'slow') {
          started.complete();
          return slow.future;
        }
        return const NetworkReply(
          200,
          '{}',
          setCookies: ['sid=B; Path=/private; Max-Age=900'],
        );
      };
      final first = a.request(net, 'GET', '$me?slow');
      await started.future;
      await a.request(net, 'GET', me);
      slow.complete(
        const NetworkReply(
          200,
          '{}',
          setCookies: ['sid=stale; Path=/private; Max-Age=900'],
        ),
      );
      await first;
      await a.request(net, 'GET', me);
      expect(seen.last, 'sid=B');
    },
  );
}
