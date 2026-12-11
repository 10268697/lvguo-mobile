#!/usr/bin/env python3
"""构建前把 `android/app/src/main/jniLibs` 里的内置核心替换为上游 lvguo-core 最新版本。

上游 `Amor5207/lvguo-core` 的核心产物发布在 `core-v*` 标签下，并附带符合
`sdk/UPDATE_SPEC.md` 的 `core-manifest.json`（含各平台 url / sha256 / size）。
本脚本按清单校验后落盘，保证每次发版的 APK 都自带最新核心；即便热更不可用也能播。

用法：
  python3 tool/sync_upstream_core.py --dest android/app/src/main/jniLibs
  python3 tool/sync_upstream_core.py --dest ... --allow-fail
"""

import argparse
import hashlib
import json
import os
import shutil
import sys
import urllib.request
from pathlib import Path

API = "https://api.github.com/repos/{repo}/releases?per_page=30"
DOWNLOAD = "https://github.com/{repo}/releases/download/{tag}/core-manifest.json"
TARGET_TO_ABI = {
    "android-arm64-v8a": "arm64-v8a",
}
# 本项目只发布 arm64-v8a（v8a）单一架构，其余架构目录同步时一并清掉
STALE_ABI_DIRS = ("armeabi-v7a", "x86", "x86_64")


def fetch(url: str, timeout: int = 120) -> bytes:
    headers = {"User-Agent": "lvguo-mobile-ci", "Accept": "application/vnd.github+json, */*"}
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    # 只对 api.github.com 带令牌，避免把凭据发给仓库下载域名
    if token and url.startswith("https://api.github.com/"):
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dest", required=True, help="android jniLibs 目录")
    ap.add_argument("--repo", default="Amor5207/lvguo-core")
    ap.add_argument("--tag", default="", help="指定 core-v* 标签（留空自动取上游最新）")
    ap.add_argument(
        "--version-file",
        default="assets/core_version.txt",
        help="写入包内基线 core 版本，供宿主判断热更是否比内置版本更新（留空跳过）",
    )
    ap.add_argument("--allow-fail", action="store_true", help="失败时只告警，保留仓库内置核心")
    args = ap.parse_args()

    try:
        if args.tag:
            tag = args.tag
            manifest_url = DOWNLOAD.format(repo=args.repo, tag=tag)
        else:
            releases = json.loads(fetch(API.format(repo=args.repo)).decode("utf-8"))
            release = next(
                (r for r in releases if str(r.get("tag_name", "")).startswith("core-v")), None
            )
            if release is None:
                raise RuntimeError("上游没有 core-v* 发布")
            tag = release["tag_name"]
            assets = {a["name"]: a for a in release.get("assets", [])}
            manifest_asset = assets.get("core-manifest.json")
            if manifest_asset is None:
                raise RuntimeError(f"{tag} 缺少 core-manifest.json")
            manifest_url = manifest_asset["browser_download_url"]

        manifest = json.loads(fetch(manifest_url).decode("utf-8"))
        artifacts = manifest.get("artifacts") or {}

        dest = Path(args.dest)
        for target, abi in TARGET_TO_ABI.items():
            art = artifacts.get(target)
            if not art:
                raise RuntimeError(f"{tag} 清单缺少 {target}")
            data = fetch(art["url"])
            size = int(art.get("size") or 0)
            if size and len(data) != size:
                raise RuntimeError(f"{target} 大小校验失败 {len(data)}/{size}")
            digest = hashlib.sha256(data).hexdigest()
            if art.get("sha256") and digest != art["sha256"].lower():
                raise RuntimeError(f"{target} SHA-256 校验失败")
            out = dest / abi / "liblvguo_core.so"
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(data)
            print(f"[core] {target} <- {tag} ({len(data)} bytes, sha256={digest[:12]}…) -> {out}")

        for abi in STALE_ABI_DIRS:
            stale = dest / abi
            if stale.is_dir():
                shutil.rmtree(stale, ignore_errors=True)
                print(f"[core] 移除多余架构目录 {stale}")

        version = str(manifest.get("version") or "").strip()
        if version and args.version_file:
            vf = Path(args.version_file)
            vf.parent.mkdir(parents=True, exist_ok=True)
            vf.write_text(version + "\n", encoding="utf-8")
            print(f"[core] 包内基线版本写入 {vf} -> {version}")

        print(f"[core] 已同步上游核心 {manifest.get('version')} / {tag}")
        return 0
    except Exception as exc:  # noqa: BLE001
        if args.allow_fail:
            print(f"[core] 同步上游核心失败，保留仓库内置版本：{exc}", file=sys.stderr)
            return 0
        print(f"[core] 同步上游核心失败：{exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
