"""在已经构建的独立宿主上投递签名包，核对本次运行的验收回执。"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
HOST = ROOT / 'test_host' / 'build'
APPLE_ID = 'com.deskbtm.musaic.lab.extensionLabHost'
ANDROID_ID = 'com.deskbtm.musaic.lab.extension_lab_host'


def run(*args, check=True):
    return subprocess.run(args, check=check, text=True, capture_output=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('platform', choices=['android', 'ios-simulator', 'macos'])
    parser.add_argument('--device')
    args = parser.parse_args()
    token = str(uuid.uuid4())
    packages = [ROOT / '.lab/inbox' / f'{name}.musaic' for name in ('hello', 'catalog', 'update')]
    if not all(p.is_file() for p in packages):
        parser.error('先在实验目录运行 dart run bin/prepare.dart')
    if args.platform == 'android':
        adb = ['adb'] + (['-s', args.device] if args.device else [])
        run(*adb, 'install', '-r', HOST / 'app/outputs/flutter-apk/app-release.apk')
        inbox = f'/sdcard/Android/data/{ANDROID_ID}/files/extension-lab'
        # 先让应用创建专属目录。由 shell 创建时 Android 16 会拒绝应用读写。
        if run(*adb, 'shell', 'test', '-d', inbox, check=False).returncode:
            run(*adb, 'shell', 'am', 'start', '-S', '-n', f'{ANDROID_ID}/.MainActivity')
            for _ in range(60):
                if not run(*adb, 'shell', 'test', '-f', f'{inbox}/report.json', check=False).returncode:
                    break
                time.sleep(.5)
            else:
                raise SystemExit('Android 宿主未能创建自己的投递目录')
        for package in packages:
            run(*adb, 'push', package, f'{inbox}/{package.name}')
        with tempfile.TemporaryDirectory() as temp:
            marker = Path(temp) / 'run-id.txt'
            marker.write_text(token)
            run(*adb, 'push', marker, f'{inbox}/run-id.txt')
        run(*adb, 'shell', 'am', 'start', '-S', '-n', f'{ANDROID_ID}/.MainActivity')
        def read():
            return run(*adb, 'shell', 'cat', f'{inbox}/report.json', check=False).stdout
    else:
        if args.platform == 'ios-simulator':
            device = args.device or 'booted'
            app = HOST / 'ios/iphonesimulator/Runner.app'
            run('xcrun', 'simctl', 'install', device, app)
            container = run('xcrun', 'simctl', 'get_app_container', device, APPLE_ID, 'data')
            inbox = Path(container.stdout.strip()) / 'Documents/extension-lab'
        else:
            app = HOST / 'macos/Build/Products/Release/extension_lab_host.app'
            inbox = Path.home() / 'Library/Containers' / APPLE_ID / 'Data/Documents/extension-lab'
            if not inbox.parent.exists():
                run('open', '-n', app)
                for _ in range(50):
                    if inbox.exists():
                        break
                    time.sleep(.2)
        inbox.mkdir(parents=True, exist_ok=True)
        for package in packages:
            shutil.copyfile(package, inbox / package.name)
        (inbox / 'run-id.txt').write_text(token)
        if args.platform == 'ios-simulator':
            run('xcrun', 'simctl', 'launch', '--terminate-running-process', device, APPLE_ID)
        else:
            run('open', '-n', app)
        read = (inbox / 'report.json').read_text

    for _ in range(120):
        try:
            report = json.loads(read())
        except (FileNotFoundError, json.JSONDecodeError):
            report = {}
        if report.get('run') == token:
            print(json.dumps(report, ensure_ascii=False, indent=2))
            correct_mode = report['release'] == (args.platform != 'ios-simulator')
            if not report['passed'] or not correct_mode:
                raise SystemExit(1)
            return
        time.sleep(.5)
    raise SystemExit('宿主未在 60 秒内写回本次运行结果')


if __name__ == '__main__':
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(error.stderr or error.stdout or str(error))
