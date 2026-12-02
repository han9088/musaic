#!/usr/bin/env python3
"""Run the Musaic interaction benchmarks on a connected phone."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
SUITES = ("all", "canvas", "coverflow", "home", "audius", "audiusLive")


def main():
    parser = argparse.ArgumentParser(description="在真机上运行 Musaic Profile 性能测试")
    parser.add_argument("suite", choices=SUITES, default="all", nargs="?",
                        help="测试组，默认运行全部可重复样本")
    parser.add_argument("-d", "--device", metavar="ID", help="指定 flutter devices 中的真机 ID")
    parser.add_argument("--live", action="store_true", help="在全套测试中加入 Audius 公网样本")
    args = parser.parse_args()
    if args.live and args.suite != "all":
        parser.error("--live 用于全套测试。单跑公网样本请用 audiusLive。")

    flutter = ["mise", "exec", "--", "flutter"] if shutil.which("mise") else ["flutter"]
    if not shutil.which(flutter[0]):
        parser.exit(1, "找不到 Flutter。请先按 mise.toml 安装项目 SDK。\n")
    discovery = subprocess.run([*flutter, "devices", "--machine"], cwd=ROOT,
                               stdout=subprocess.PIPE, text=True)
    if discovery.returncode:
        if discovery.stdout:
            print(discovery.stdout, file=sys.stderr)
        return discovery.returncode
    phones = [
        d for d in json.loads(discovery.stdout)
        if d["isSupported"] and not d["emulator"]
        and (d["targetPlatform"].startswith("android-") or d["targetPlatform"] == "ios")
    ]
    if not phones:
        parser.exit(1, "没有可用真机。请连接并解锁 Android 或 iPhone，确认已授权调试。\n")
    # Prefer Android for the existing on-device baseline. IDs break ties
    # consistently when multiple phones of the same platform are connected.
    phones.sort(key=lambda d: (d["targetPlatform"] == "ios", d["id"]))
    device = phones[0]
    if args.device:
        device = next((d for d in phones if d["id"] == args.device), None)
        if device is None:
            available = "\n".join(f'  {d["name"]}  {d["id"]}' for d in phones)
            parser.exit(1, f"找不到真机 {args.device}。可用设备如下\n{available}\n")

    env = os.environ.copy()
    target = "--target=test/performance/benchmark.dart"
    defines = [f"--dart-define=PERF_SUITE={args.suite}"]
    if args.live:
        defines.append("--dart-define=PERF_INCLUDE_LIVE_AUDIUS=true")
    if device["targetPlatform"] == "ios":
        env["FLUTTER_XCODE_MUSAIC_PERF_SUFFIX"] = ".performance"
        build = ["ios"]
        binary = "build/ios/iphoneos/Runner.app"
    else:
        env["ORG_GRADLE_PROJECT_musaicPerformanceTest"] = "true"
        build = ["apk", "--target-platform", device["targetPlatform"]]
        binary = "build/app/outputs/flutter-apk/app-profile.apk"
    print(f'运行 {args.suite} · {device["name"]} ({device["id"]})', flush=True)
    result = subprocess.run([*flutter, "build", *build, "--profile", target, *defines],
                            cwd=ROOT, env=env)
    if result.returncode:
        return result.returncode
    # Give drive the freshly built package so install, retries and cleanup
    # all use its test application ID, even after a regular profile build.
    return subprocess.run([
        *flutter, "drive", "--no-pub", "--profile", "-d", device["id"], target,
        "--driver=test/performance/driver.dart", f"--use-application-binary={binary}",
    ], cwd=ROOT, env=env).returncode


if __name__ == "__main__":
    sys.exit(main())
