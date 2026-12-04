Pod::Spec.new do |s|
  s.name = 'musaic_audio_darwin'
  s.version = '0.1.0'
  s.summary = 'Swift audio playback and sound effects for Musaic'
  s.homepage = 'https://github.com/deskbtm/musaic'
  s.license = { :type => 'MIT', :file => '../LICENSE' }
  s.author = 'Musaic contributors'
  s.source = { :path => '.' }
  s.source_files = 'musaic_audio_darwin/Sources/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '13.0'
  s.osx.deployment_target = '10.15'
  s.swift_version = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
