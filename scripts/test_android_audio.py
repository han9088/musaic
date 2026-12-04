#!/usr/bin/env python3
"""Build and run the Musaic Android audio suite on a connected phone."""
import argparse
import functools
import http.server
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
from android_gapless_capture import GaplessCapture

ROOT = Path(__file__).resolve().parents[1]


class AudioFixtures(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, capture=None, **kwargs):
        self.capture = capture
        super().__init__(*args, **kwargs)

    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == '/gapless-a.wav' and self.capture is not None:
            self.capture.start()
        if self.path == '/redirect':
            if self.headers.get('X-Musaic-Test') != 'audio':
                self.send_error(403)
                return
            self.send_response(302)
            self.send_header('Location', '/tone.mp3')
            self.end_headers()
            return
        if self.path == '/radio':
            audio = Path(self.directory, 'tone.mp3').read_bytes()
            metadata = b"StreamTitle='Musaic radio';StreamUrl='https://example.org/';"
            block = metadata.ljust((len(metadata) + 15) // 16 * 16, b'\0')
            self.send_response(200)
            self.send_header('Content-Type', 'audio/mpeg')
            self.send_header('icy-name', 'Musaic test station')
            self.send_header('icy-metaint', '4096')
            self.send_header('icy-br', '160')
            self.end_headers()
            try:
                for offset in range(0, len(audio), 4096):
                    chunk = audio[offset:offset + 4096]
                    self.wfile.write(chunk)
                    if len(chunk) == 4096:
                        self.wfile.write(bytes([len(block) // 16]) + block)
            except (ConnectionResetError, BrokenPipeError):
                pass
            return
        super().do_GET()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('-d', '--device', required=True, help='adb device serial')
    parser.add_argument('--capture-gapless', action='store_true',
                        help='measure the digital output using scrcpy audio duplication (Android 13+)')
    args = parser.parse_args()
    adb = ['adb', '-s', args.device]
    abi = subprocess.check_output([*adb, 'shell', 'getprop', 'ro.product.cpu.abi'], text=True).strip()
    target_platform = {'arm64-v8a': 'android-arm64', 'armeabi-v7a': 'android-arm', 'x86_64': 'android-x64'}[abi]
    with tempfile.TemporaryDirectory(prefix='musaic-android-audio-') as temp:
        directory = Path(temp)
        shutil.copyfile(ROOT / 'assets/sounds/jrpg_piano.mp3', directory / 'tone.mp3')
        for name, hz, seconds in [('gapless-a', 600, 4), ('gapless-b', 1200, 2)]:
            subprocess.run(['ffmpeg', '-v', 'error', '-f', 'lavfi', '-i',
                            f'sine=frequency={hz}:sample_rate=48000:duration={seconds}',
                            f'{name}.wav'], cwd=temp, check=True)
        subprocess.run(['ffmpeg', '-v', 'error', '-i', 'tone.mp3', '-t', '4',
                        '-c:a', 'aac', '-b:a', '64k', '-f', 'dash', '-seg_duration', '1',
                        '-hls_playlist', '1', 'stream.mpd'], cwd=temp, check=True)
        capture = GaplessCapture(args.device, directory) if args.capture_gapless else None
        server = http.server.ThreadingHTTPServer(('127.0.0.1', 0),
                    functools.partial(AudioFixtures, directory=temp, capture=capture))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        port = subprocess.check_output([*adb, 'reverse', 'tcp:0', f'tcp:{server.server_port}'], text=True).strip()
        try:
            env = dict(os.environ, ORG_GRADLE_PROJECT_musaicPerformanceTest='true')
            target = '--target=test/services/audio/android_audio_device_test.dart'
            defines = ['--dart-define=MUSAIC_TEST_AUDIUS_LIVE=true',
                       f'--dart-define=MUSAIC_ANDROID_FIXTURE_PORT={int(port)}']
            subprocess.run(['flutter', 'build', 'apk', '--no-pub', '--profile', '--target-platform',
                            target_platform, target, *defines], cwd=ROOT, env=env, check=True)
            subprocess.run(['flutter', 'drive', '--no-pub', '--profile', '-d', args.device, target,
                            '--driver=test/services/audio/android_audio_driver.dart',
                            '--use-application-binary=build/app/outputs/flutter-apk/app-profile.apk'],
                           cwd=ROOT, env=env, check=True)
            if capture is not None:
                capture.verify()
        finally:
            if capture is not None:
                capture.close()
            subprocess.run([*adb, 'reverse', '--remove', f'tcp:{port}'], check=False)
            server.shutdown()
            server.server_close()


if __name__ == '__main__':
    main()
