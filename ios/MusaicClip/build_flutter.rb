# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'pathname'
require 'uri'
require 'yaml'

# 只在当前 Target 的中间目录裁剪资源和插件图，沿用主工程已经解析的包和源码。
root = ENV.fetch('FLUTTER_APPLICATION_PATH')
stage = File.join(ENV.fetch('TARGET_TEMP_DIR'), 'ClipInputs')
tool = File.join(stage, '.dart_tool')
FileUtils.mkdir_p(tool)

def write_changed(path, contents)
  File.write(path, contents) unless File.exist?(path) && File.read(path) == contents
end

def link_source(source, link)
  FileUtils.ln_sf(source, link) unless File.symlink?(link) && File.readlink(link) == source
end

%w[assets lib shaders pubspec.lock ios/Flutter/AppFrameworkInfo.plist].each do |name|
  link = File.join(stage, name)
  FileUtils.mkdir_p(File.dirname(link))
  link_source(File.join(root, name), link)
end

spec = YAML.load_file(File.join(root, 'pubspec.yaml'))
deps = %w[
  flutter flutter_localizations camera google_fonts material_ui musaic_audio musaic_audio_darwin
  phosphoricons_flutter pulsar_haptics shared_preferences
]
spec['dependencies'] = spec.fetch('dependencies').slice(*deps)
spec.delete('dev_dependencies')
spec.delete('dependency_overrides')
flutter = spec.fetch('flutter')
flutter.delete('generate')
flutter.delete('fonts')
flutter['assets'] = %w[
  assets/albums/ assets/sounds/jrpg_piano.mp3 assets/textures/dialog_noise.png
  assets/google_fonts/Inter-Regular.ttf assets/google_fonts/Inter-SemiBold.ttf
  assets/google_fonts/OFL-Inter.txt
]
flutter['shaders'] = %w[shaders/gesture_guide_spotlight.frag]
write_changed(File.join(stage, 'pubspec.yaml'), spec.to_yaml)

source_tool = File.join(root, '.dart_tool')
config = JSON.parse(File.read(File.join(source_tool, 'package_config.json')))
config.fetch('packages').each do |pkg|
  if pkg.fetch('name') == spec.fetch('name')
    pkg['rootUri'] = '../'
    next
  end
  uri = URI.parse(pkg.fetch('rootUri'))
  if pkg.fetch('name') == 'phosphoricons_flutter'
    source = File.expand_path(URI::DEFAULT_PARSER.unescape(uri.path), source_tool)
    target = File.join(stage, 'phosphoricons_flutter')
    FileUtils.mkdir_p(target)
    %w[lib LICENSE].each { |name| link_source(File.join(source, name), File.join(target, name)) }
    # Flutter 保留完全未引用的字体文件。Clip 只需要这三套 Phosphor 图标。
    font_spec = YAML.load_file(File.join(source, 'pubspec.yaml'))
    font_spec.fetch('flutter').fetch('fonts').select! do |font|
      %w[PhosphorRegular PhosphorBold PhosphorFill].include?(font.fetch('family'))
    end
    write_changed(File.join(target, 'pubspec.yaml'), font_spec.to_yaml)
    pkg['rootUri'] = '../phosphoricons_flutter/'
    next
  end
  next if uri.absolute?
  path = File.expand_path(URI::DEFAULT_PARSER.unescape(uri.path), source_tool)
  pkg['rootUri'] = URI::Generic.build(scheme: 'file', path: URI::DEFAULT_PARSER.escape(path)).to_s
end
write_changed(File.join(tool, 'package_config.json'), JSON.generate(config))
graph = JSON.parse(File.read(File.join(source_tool, 'package_graph.json')))
app = graph.fetch('packages').find { |pkg| pkg['name'] == spec.fetch('name') }
app['dependencies'] = deps
app['devDependencies'] = []
write_changed(File.join(tool, 'package_graph.json'), JSON.generate(graph))

# Xcode 共用 BUILT_PRODUCTS_DIR。两个 Dart 入口生成的 App.framework 必须分别构建和嵌入。
ENV['FLUTTER_TARGET'] = 'lib/main_clip.dart'
ENV['FLUTTER_APPLICATION_PATH'] = stage
products = Pathname.new(ENV.fetch('TARGET_TEMP_DIR')).join('FlutterProducts')
ENV['BUILT_PRODUCTS_DIR'] = products.to_s
# Flutter 在 Debug 下通过此路径写入调试服务声明，实际 Info.plist 位于 Clip 的应用包内。
plist = Pathname.new(ENV.fetch('TARGET_BUILD_DIR')).join(ENV.fetch('INFOPLIST_PATH'))
ENV['INFOPLIST_PATH'] = plist.relative_path_from(products).to_s
exec('/bin/sh', File.join(ENV.fetch('FLUTTER_ROOT'), 'packages/flutter_tools/bin/xcode_backend.sh'), ARGV.fetch(0))
