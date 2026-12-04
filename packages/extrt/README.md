# Extension Runtime

Extension Runtime (`extrt`) lets a Dart or Flutter host install signed Dart plugins and run them in separate isolates. Each plugin gets a host-bound identity, network grants and optional storage and account access. The host chooses its trust key, installation directory and user interface.

| Package | Used by |
| --- | --- |
| `extrt_sdk` | Plugin authors. Declares the lifecycle, configuration, permissions and guest context. |
| `extrt` | Hosts. Verifies and installs packages, manages host calls, network grants, accounts and storage. |
| `extrt_dart_eval` | Hosts and builders. Provides the XVC interpreter and its matching bytecode compiler through separate libraries. |
| `extrt_compiler` | Builders. Reads the constant configuration, checks source imports and exported methods, and provides the build and debug CLI. |

## Build and call a plugin

Copy this directory into your project and keep the four package directories together. From `extrt_compiler/`, use Dart 3.12 or later in the supported 3.x SDK range. The Hello example contains the two files a plugin author supplies. Its counter belongs to one running instance.

```sh
dart pub get
dart run bin/extrt.dart keygen .extrt
dart run bin/extrt.dart analyze example/hello
dart run bin/extrt.dart build example/hello .extrt/hello.extrt .extrt/builder.key
dart run bin/extrt.dart inspect .extrt/hello.extrt .extrt/trust.pub
dart run bin/extrt.dart call .extrt/hello.extrt .extrt/trust.pub greeting
dart test test/independent_host_test.dart
```

Run `keygen` once for a builder. Keep its private key on the build side. The host ships the corresponding public key. The default package format uses the `.extrt` suffix.

## Load a plugin in another app

Add path dependencies on `extrt` and `extrt_dart_eval` to the host. Point them at the respective subdirectories of your copy. Resolve the public key and private application directory on the host side.

```dart
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:extrt/extrt.dart';
import 'package:extrt_dart_eval/extrt_dart_eval.dart';

Future<List<Object?>> countTwice(File file, Directory directory,
    SimplePublicKey trustedBuilder) async {
  final store = ExtensionPackageStore(
    format: defaultExtensionFormat,
    directoryForPackages: () async => directory,
    trustedKey: () async => trustedBuilder,
  );
  final installed = await store.install(file.uri.pathSegments.last, file.path);
  final artifact = await store.readInstalled(installed.id);
  final session = ExtensionHost(artifact, logger: (id, message) => stderr.writeln('[$id] $message'));
  final runtime = DartEvalRuntime<Never>();
  try {
    await runtime.initialize();
    final plugin = await runtime.load(artifact, session);
    return [await plugin.invoke('count'), await plugin.invoke('count')];
  } finally {
    await runtime.dispose();
    session.close();
  }
}
```

The example returns `[1, 2]`. Add `cryptography` as a direct dependency when importing its key types. Use `store.load()` to list previously installed plugins. Installing a valid package with the same ID replaces its file. A newly loaded instance gets fresh grants.

## Permissions, accounts and custom operations

A plugin declares each HTTPS origin, method and path in a `NetworkPermission`. Exact paths and trailing `/**` subtrees are supported. Inspect `session.network.rules` in the host, then call `grant(index)` when a user approves a rule or `revoke(index)` when they withdraw it. Grants start empty. Revocation cancels matching in-flight requests. Authenticated requests also require a current account session and are restricted to the declared API origin.

Supply `openStorage` to enable durable, host-scoped JSON storage. The optional `ExtensionAccount.open` accepts the host's secure session store, authorization callback and redirect URI. Cookie login additionally uses the host's isolated browser interaction.

A host with typed domain capabilities can define its own SDK. Its builder supplies an `ExtensionFormat`, SDK imports and typed dispatch to `analyzeSources`. A format can associate an account declaration with a specific domain capability. A trusted host can subclass `ExtensionHost` to handle its own operation names and payload limits. Both sides of a custom bytecode bridge must use the same URI.
