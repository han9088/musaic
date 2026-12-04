import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_compiler/musaic_extension_compiler.dart'
    show readConfig;
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/compiler.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:test/test.dart';
import '../bin/lab_compiler.dart';

class _Store implements ExtensionSessionStore {
  final values = <String, String>{};
  bool failDeletion = false;
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      if (failDeletion) throw StateError('Storage temporarily unavailable');
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

class _WireInstance implements ExtensionInstance {
  _WireInstance(this.config, this.response);
  @override
  final ExtensionConfig config;
  Object? response;
  @override
  Future<Object?> invoke(String method, [Object? args]) async => response;
  @override
  Future<void> dispose() async {}
}

void main() {
  late ExtensionArtifact artifact;
  late Process server;
  late Uri local;
  late ExtensionAccount account;
  late ExtensionHost host;
  late ExtensionRuntime runtime;
  late ExtensionInstance instance;
  final client = HttpClient();
  final store = _Store();
  var exchanges = 0, protectedGets = 0;
  const password = 'temporary-test-listener';
  Future<NetworkReply> exchange(
    String method,
    Uri logical,
    Map<String, String> headers,
    String? body,
    void Function() recheck,
  ) async {
    expect(logical.origin, 'https://records.example.org');
    final req = await client.openUrl(
      method,
      local.replace(
        path: logical.path,
        query: logical.hasQuery ? logical.query : null,
      ),
    );
    req.followRedirects = false;
    headers.forEach((name, value) => req.headers.set(name, value));
    if (body != null) {
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    recheck();
    final res = await req.close();
    if (logical.path == '/oauth/token') exchanges++;
    if (logical.path.startsWith('/v1/')) protectedGets++;
    return NetworkReply(
      res.statusCode,
      await utf8.decoder.bind(res).join(),
      location: res.headers.value('location'),
    );
  }

  Future<Uri> browser(Uri auth, Uri callback) async {
    final page = await exchange('GET', auth, {}, null, () {});
    expect(page.status, 200);
    final form = RegExp(
      'name="form" value="([^"]+)"',
    ).firstMatch(page.body)!.group(1);
    final grant = await exchange(
      'POST',
      auth.resolve('/authorize'),
      {},
      Uri(queryParameters: {'form': form, 'password': password}).query,
      () {},
    );
    expect(grant.status, 302);
    return Uri.parse(grant.location!);
  }

  setUpAll(() async {
    server = await Process.start(
      'python3',
      ['examples/record_shelf/server.py', '--port', '0', '--token-ttl', '12'],
      environment: {'RECORD_SHELF_PASSWORD': password},
    );
    addTearDown(() async {
      client.close(force: true);
      server.kill();
      await server.exitCode;
    });
    final port = int.parse(
      await utf8.decoder
          .bind(server.stdout)
          .transform(const LineSplitter())
          .first,
    );
    local = Uri.parse('http://127.0.0.1:$port');
    final sources = await labSources(Directory('examples/record_shelf'));
    final key = await Ed25519().newKeyPair();
    final bytes = await signExtension(
      sources.config,
      xvcDescriptor,
      compileXvc(sources.packages),
      key,
    );
    artifact = await ExtensionArtifact.verify(
      bytes,
      await key.extractPublicKey(),
    );
  });
  setUp(() async {
    store.values.clear();
    exchanges = 0;
    protectedGets = 0;
    account = await ExtensionAccount.open(
      artifact.config.id,
      artifact.config.account!,
      store,
      browser,
      transport: exchange,
    );
    host = ExtensionHost(
      artifact,
      logger: (_, _) {},
      account: account,
      accountTransport: exchange,
    );
    runtime = FlutterEvalRuntime(timeout: const Duration(seconds: 15));
    await runtime.initialize();
    instance = await runtime.load(artifact, host);
    addTearDown(runtime.dispose);
  });
  test(
    'private HTTP catalog, source isolation, PKCE, rotated token and logout through signed bytecode',
    () async {
      const query = CatalogQuery(limit: 1);
      await expectLater(
        instance.queryAlbums(query),
        throwsA(isA<ExtensionRuntimeException>()),
      );
      expect(protectedGets, 0);
      await account.signIn();
      expect(account.signedIn, isTrue);
      await expectLater(
        instance.currentUser(),
        throwsA(isA<ExtensionRuntimeException>()),
      );
      expect(protectedGets, 0);
      host.network.grant(0);
      final user = await instance.currentUser();
      expect(user.name, 'Shelf Listener');
      await account.bindUser(user.id, account.revision);
      final albums = await instance.queryAlbums(query);
      expect(albums.items.single.title, 'Dawn Sessions');
      expect(
        (await instance.queryAlbums(
          CatalogQuery(limit: 1, cursor: albums.nextCursor),
        )).items.single.title,
        'Dusk Sessions',
      );
      final artist = (await instance.queryArtists(
        const CatalogQuery(text: 'Larks'),
      )).items.single;
      expect(
        (await instance.queryAlbums(
          CatalogQuery(parent: artist.ref),
        )).items.single.ref.id,
        'dawn',
      );
      final playlist = (await instance.queryPlaylists(
        const CatalogQuery(),
      )).items.single;
      final tracks = await instance.queryTracks(
        CatalogQuery(parent: playlist.ref),
      );
      expect(tracks.items.map((t) => t.ref.id), ['intro', 'loose']);
      expect(tracks.items.last.album, isNull);
      expect(
        (await instance.queryTracks(
          CatalogQuery(parent: albums.items.single.ref),
        )).items.single.title,
        'First Light',
      );
      final art = await instance.queryArtwork(
        CatalogQuery(parent: albums.items.single.ref),
      );
      expect(art.items.single.url, endsWith('/images/dawn.svg'));
      final artwork = await exchange(
        'GET',
        Uri.parse(art.items.single.url),
        {},
        null,
        () {},
      );
      expect(artwork.body, contains('<svg'));
      expect(
        (await instance.queryAlbums(
          CatalogQuery(item: albums.items.single.ref),
        )).items.single.title,
        'Dawn Sessions',
      );
      final before = protectedGets;
      await expectLater(
        instance.queryAlbums(
          const CatalogQuery(
            item: ResourceId('another', MusicResourceKind.album, 'dawn'),
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        account.request(host.network, 'GET', 'https://elsewhere.example/v1/me'),
        throwsStateError,
      );
      expect(protectedGets, before);
      expect(exchanges, greaterThan(1));
      final other = await ExtensionAccount.open(
        'another',
        artifact.config.account!,
        store,
        browser,
        transport: exchange,
      );
      expect(other.signedIn, isFalse);
      other.close();
      await runtime.dispose();
      final reopened = await ExtensionAccount.open(
        'record_shelf',
        artifact.config.account!,
        store,
        browser,
        transport: exchange,
      );
      expect(reopened.signedIn, isTrue);
      expect(reopened.userId, user.id);
      await reopened.signOut();
      expect(reopened.userId, isNull);
      expect(reopened.signedIn, isFalse);
      await expectLater(
        reopened.request(
          host.network,
          'GET',
          'https://records.example.org/v1/me',
        ),
        throwsStateError,
      );
      expect(store.values, isEmpty);
      reopened.close();
    },
  );
  test('a failed keychain deletion allows the user to retry logout', () async {
    await account.signIn();
    store.failDeletion = true;
    try {
      await expectLater(account.signOut(), throwsStateError);
      expect(account.signedIn, isTrue);
      expect(store.values, isNotEmpty);
    } finally {
      store.failDeletion = false;
    }
    await account.signOut();
    expect(account.signedIn, isFalse);
    expect(store.values, isEmpty);
  });
  test(
    'multiple sessions share one refresh and logout invalidates pending reads',
    () async {
      final peer = await ExtensionAccount.open(
        artifact.config.id,
        artifact.config.account!,
        store,
        browser,
        transport: exchange,
      );
      addTearDown(peer.close);
      await account.signIn();
      expect(peer.signedIn, isTrue);
      host.network.grant(0);
      const target = 'https://records.example.org/v1/me';
      final before = exchanges;
      await Future.wait([
        account.request(host.network, 'GET', target),
        peer.request(host.network, 'GET', target),
      ]);
      expect(exchanges - before, 1);
      final started = Completer<void>(), release = Completer<void>();
      final gated = ExtensionNetwork(
        artifact.config.permissions,
        accountTransport: (method, uri, headers, body, check) async {
          started.complete();
          await release.future;
          check();
          return NetworkReply(200, '{}');
        },
      )..grant(0);
      addTearDown(gated.close);
      final call = peer.request(gated, 'GET', target);
      final denied = expectLater(call, throwsStateError);
      await started.future;
      await account.signOut();
      release.complete();
      await denied;
      expect(peer.signedIn, isFalse);
      expect(store.values, isEmpty);
    },
  );
  test(
    'credentialed responses never follow a redirect even to another permitted path',
    () async {
      await account.signIn();
      var sends = 0;
      final network = ExtensionNetwork(
        artifact.config.permissions,
        accountTransport: (method, uri, headers, body, check) async {
          sends++;
          expect(headers.containsKey('Authorization'), isTrue);
          return NetworkReply(
            302,
            '',
            location: 'https://records.example.org/v1/other',
          );
        },
      )..grant(0);
      addTearDown(network.close);
      await expectLater(
        account.request(network, 'GET', 'https://records.example.org/v1/me'),
        throwsStateError,
      );
      expect(sends, 1);
    },
  );
  test(
    'private token manifest round trips and the host supplies a declared API key header',
    () async {
      final config = readConfig("""
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';
const config=ExtensionConfig(id:'record_shelf',name:'Token Shelf',version:'1.0.1',author:'Lab',entrypoint:'RecordShelf',
  capabilities:[MusicCapability.authentication],
  permissions:[NetworkPermission(origin:'https://records.example.org',methods:[HttpMethod.get],paths:['/v1/me'])],
  account:TokenAccountConfig(apiOrigin:'https://records.example.org',header:'X-Api-Key',scheme:''));
""");
      final key = await Ed25519().newKeyPair();
      final packed = await signExtension(
        config,
        artifact.descriptor,
        artifact.code,
        key,
      );
      final verified = await ExtensionArtifact.verify(
        packed,
        await key.extractPublicKey(),
      );
      final tokens = await ExtensionAccount.open(
        config.id,
        verified.config.account!,
        store,
        (a, r) => fail('Unexpected OAuth'),
      );
      addTearDown(tokens.close);
      await expectLater(
        tokens.signInWithToken('invalid\r\nheader'),
        throwsFormatException,
      );
      await tokens.signInWithToken('test:key@record-shelf');
      expect(account.signedIn, isFalse);
      var accept = true;
      final network = ExtensionNetwork(
        config.permissions,
        accountTransport: (method, uri, headers, body, check) async {
          expect(headers, {'X-Api-Key': 'test:key@record-shelf'});
          return NetworkReply(accept ? 200 : 401, '{}');
        },
      )..grant(0);
      addTearDown(network.close);
      expect(
        (await tokens.request(
          network,
          'GET',
          'https://records.example.org/v1/me',
        )).status,
        200,
      );
      accept = false;
      expect(
        (await tokens.request(
          network,
          'GET',
          'https://records.example.org/v1/me',
        )).status,
        401,
      );
      expect(tokens.signedIn, isFalse);
    },
  );

  test(
    'catalog wire rejects foreign identities, wrong exact IDs, oversized pages and insecure artwork',
    () async {
      final row = {
        'sourceId': 'record_shelf',
        'kind': 'album',
        'id': 'one',
        'title': 'One',
      };
      Map page(List<Object?> rows) => {
        'version': 1,
        'items': rows,
        'nextCursor': null,
      };
      final fake = _WireInstance(
        artifact.config,
        page([
          {...row, 'sourceId': 'other'},
        ]),
      );
      await expectLater(
        fake.queryAlbums(const CatalogQuery()),
        throwsFormatException,
      );
      fake.response = page([row]);
      await expectLater(
        fake.queryAlbums(
          const CatalogQuery(
            item: ResourceId('record_shelf', MusicResourceKind.album, 'two'),
          ),
        ),
        throwsFormatException,
      );
      fake.response = page([row, row]);
      await expectLater(
        fake.queryAlbums(const CatalogQuery(limit: 1)),
        throwsFormatException,
      );
      fake.response = page([
        {...row, 'kind': 'artwork', 'url': 'http://records.example.org/image'},
      ]);
      await expectLater(
        fake.queryArtwork(const CatalogQuery()),
        throwsFormatException,
      );
      fake.response = {...page([]), 'version': 15};
      await expectLater(
        fake.queryTracks(const CatalogQuery()),
        throwsFormatException,
      );
    },
  );
  test('callback mismatch and cancellation never create a session', () async {
    final wrong = await ExtensionAccount.open(
      'record_shelf',
      artifact.config.account!,
      store,
      (uri, redirect) async => redirect.replace(
        queryParameters: {'state': 'other', 'code': 'unusable'},
      ),
      transport: exchange,
    );
    await expectLater(wrong.signIn(), throwsStateError);
    expect(exchanges, 0);
    expect(store.values, isEmpty);
    wrong.close();
  });
}
