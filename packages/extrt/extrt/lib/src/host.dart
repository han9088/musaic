import 'dart:convert';
import 'dart:io';
import 'package:extrt_sdk/configuration.dart';
import 'package:extrt_sdk/storage.dart';
import 'package:extrt_sdk/storage_scope.dart';
import 'artifact.dart';
import 'account.dart';
import 'network.dart';

typedef CreateExtensionNetwork =
    ExtensionNetwork Function(
      List<NetworkPermission> rules, {
      NetworkTransport? transport,
      AccountTransport? accountTransport,
    });

class ExtensionHost<C extends Enum> {
  ExtensionHost(
    this.artifact, {
    required this.logger,
    NetworkTransport? transport,
    AccountTransport? accountTransport,
    this.account,
    this.openStorage,
    CreateExtensionNetwork createNetwork = ExtensionNetwork.new,
  }) : network = createNetwork(
         artifact.config.permissions,
         transport: transport,
         accountTransport: accountTransport,
       ) {
    if (account != null &&
        (account!.sourceId != artifact.config.id ||
            !identical(account!.config, artifact.config.account))) {
      throw StateError('Mismatched extension account');
    }
  }
  final ExtensionArtifact<C> artifact;
  final void Function(String id, String message) logger;
  final ExtensionNetwork network;
  final ExtensionAccount? account;
  final ExtensionStorage Function(ExtensionStorageScope scope)? openStorage;
  bool _closed = false, _bound = false;
  bool get isClosed => _closed;

  void bind(ExtensionArtifact<C> verified) {
    if (_closed || _bound || !identical(artifact, verified))
      throw StateError('Host already used or mismatched');
    _bound = true;
  }

  Future<String> call(String operation, String payload) async {
    if (_closed) throw StateError('Host closed');
    if (operation == 'storageRead' ||
        operation == 'storageWrite' ||
        operation == 'storageRemove' ||
        operation == 'storageKeys') {
      return _storageCall(operation, payload);
    }
    if (payload.length > payloadLimit(operation))
      throw StateError('Host payload too large');
    switch (operation) {
      case 'platform':
        return Platform.operatingSystem;
      case 'log':
        logger(artifact.config.id, payload);
        return '';
      case 'accountStatus':
        return jsonEncode(account?.signedIn ?? false);
      case 'accountRequest':
      case 'network':
        final args = jsonDecode(payload) as List;
        if (args.length != 2)
          throw const FormatException('Expected method and URL');
        final method = args[0] as String, target = args[1] as String;
        final NetworkReply result;
        if (operation == 'accountRequest') {
          if (account == null) throw StateError('Account unavailable');
          result = await account!.request(network, method, target);
        } else {
          result = await network.request(method, target);
        }
        return jsonEncode({'status': result.status, 'body': result.body});
      default:
        return handleOperation(operation, payload);
    }
  }

  int payloadLimit(String operation) => 16384;

  Future<String> handleOperation(String operation, String payload) =>
      throw UnsupportedError('Unknown host operation: $operation');

  Future<String> _storageCall(String operation, String payload) async {
    final open = openStorage;
    if (open == null)
      throw UnsupportedError('Local storage unavailable in this host');
    const limit = 512 * 1024;
    if (payload.length > limit) throw StateError('Storage payload too large');
    final args = jsonDecode(payload);
    final length = switch (operation) {
      'storageKeys' => 1,
      'storageWrite' => 3,
      _ => 2,
    };
    if (args is! List ||
        args.length != length ||
        args.first is! bool ||
        (length > 1 && args[1] is! String)) {
      throw const FormatException('Invalid local storage call');
    }
    final scopedToAccount = args.first as bool;
    final login = account;
    final revision = login?.revision;
    final signedIn = login?.signedIn;
    final userId = login?.userId;
    var scope = ExtensionStorageScope.extension(artifact.config.id);
    if (scopedToAccount) {
      if (signedIn == true && userId == null)
        throw StateError('Account identity not yet verified');
      scope = scope.account(userId, configuration: login?.storageKey ?? '');
    }
    final storage = open(scope);
    Object? result;
    switch (operation) {
      case 'storageKeys':
        result = await storage.keys();
      case 'storageRead':
        result = await storage.read(args[1] as String);
      case 'storageWrite':
        await storage.write(args[1] as String, args[2]);
      case 'storageRemove':
        await storage.remove(args[1] as String);
    }
    if (_closed ||
        (scopedToAccount &&
            (revision != login?.revision ||
                signedIn != login?.signedIn ||
                userId != login?.userId))) {
      throw StateError('Storage session changed');
    }
    final encoded = jsonEncode(result);
    if (encoded.length > limit) throw StateError('Storage result too large');
    return encoded;
  }

  void close() {
    _closed = true;
    network.close();
    account?.close();
  }
}
