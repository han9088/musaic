#!/usr/bin/env ruby
# Runs the app's configured Darwin backend in a separate test installation.
require 'fileutils'
require 'json'

run_app = ARGV.delete('--run')
live_audius = ARGV.delete('--audius')
abort 'Usage: ruby scripts/test_darwin_audio.rb [--run|--audius] macos|IOS_DEVICE_ID' unless ARGV.size == 1 && !(run_app && live_audius)
device = ARGV.fetch(0)
platform = device == 'macos' ? 'macos' : 'ios'
root = File.expand_path('..', __dir__)
stage = File.join(root, '.dart_tool', "musaic_audio_darwin_test_#{platform}")
FileUtils.mkdir_p(stage)

# Each stage has its own pub resolution, platform projects and build products.
# Keep host builds from regenerating files in the regular application checkout.
Dir.chdir(root) do
  %w[assets shaders packages dev native].each do |name|
    link = File.join(stage, name)
    File.symlink(File.join(root, name), link) unless File.symlink?(link)
  end
  system('rsync', '-a', '--delete', 'lib/', File.join(stage, 'lib/'), exception: true)
  system('rsync', '-a', '--exclude=ephemeral', '--exclude=Pods', '--exclude=.symlinks',
         '--exclude=xcuserdata', '--exclude=Podfile.lock', '--exclude=Generated.xcconfig',
         '--exclude=flutter_export_environment.sh', "#{platform}/", File.join(stage, "#{platform}/"), exception: true)
  %w[pubspec.yaml pubspec.lock l10n.yaml .metadata].each { |name| FileUtils.cp(name, stage) }

  test_dir = File.join(stage, 'integration_test')
  FileUtils.mkdir_p(test_dir)
  %w[musaic_audio_gapless_test.dart coverflow_tick_sound_test.dart support/darwin_audio_contracts.dart audius_gapless_test.dart].each do |name|
    FileUtils.cp(File.join('integration_test', name), test_dir)
  end
  File.write(File.join(test_dir, 'darwin_test.dart'), <<~DART)
    import 'package:flutter_test/flutter_test.dart';
    import 'package:integration_test/integration_test.dart';
    import 'package:musaic_audio_darwin/musaic_audio_darwin.dart';
    import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

    import 'musaic_audio_gapless_test.dart' as queue;
    import 'coverflow_tick_sound_test.dart' as effects;
    import 'darwin_audio_contracts.dart' as contract;
    import 'audius_gapless_test.dart' as audius;

    void main() {
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();
      testWidgets('Musaic registered its Swift audio backend', (_) async {
        expect(MusaicAudioPlatform.instance, isA<MusaicAudioDarwin>());
      });
      queue.main();
      effects.main();
      contract.main();
      audius.runAudiusGaplessTest(clearTestCache: true);
    }
  DART
end

Dir.chdir(stage) do
  # Install a distinct test application, including the matching embedded Clip.
  configs = platform == 'macos' ? %w[macos/Runner/Configs/AppInfo.xcconfig] :
                                  %w[ios/Runner.xcodeproj/project.pbxproj ios/MusaicClip/Clip.xcconfig]
  configs.each do |name|
    File.write(name, File.read(name).gsub('com.deskbtm.musaic', 'com.deskbtm.musaic.darwintest'))
  end
  system('flutter', 'pub', 'get', '--offline', exception: true)
  plugins = JSON.parse(File.read('.flutter-plugins-dependencies')).fetch('plugins').fetch(platform)
  selected = plugins.map { |plugin| plugin.fetch('name') }
  abort 'Expected only the Swift native audio plugin' unless selected.include?('musaic_audio_darwin') && !selected.include?('musaic_audio')
  exec('flutter', 'run', '--no-pub', '-d', device, '-t', 'lib/main.dart') if run_app
  options = live_audius ? ['--dart-define=MUSAIC_TEST_AUDIUS_LIVE=true'] : []
  exec('flutter', 'test', '--no-pub', '-d', device, *options, 'integration_test/darwin_test.dart')
end
