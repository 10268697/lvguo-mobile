#!/usr/bin/env python3
"""生成 lvguo-mobile 软件更新清单 version.json（供 App 内「检查更新」使用）。

字段与 lib/core/update_service.dart 的 AppUpdateInfo 对齐；CI 发版时把它作为
Release 资源上传，客户端读取
https://github.com/10268697/lvguo-mobile/releases/latest/download/version.json

用法：
  python tool/gen_version_json.py \
      --apk dist/lvguo-mobile-1.0.0.apk \
      --version-name 1.0.0 --version-code 1 \
      --notes "更新说明" \
      --url "https://github.com/10268697/lvguo-mobile/releases/download/v1.0.0/lvguo-mobile-1.0.0.apk" \
      --out dist/version.json
"""

import argparse
import hashlib
import json
from pathlib import Path

DEFAULT_RELEASE_URL = (
    "https://github.com/10268697/lvguo-mobile/releases/latest/download/lvguo-mobile.apk"
)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", required=True)
    ap.add_argument("--version-name", required=True)
    ap.add_argument("--version-code", type=int, required=True)
    ap.add_argument("--notes", default="")
    ap.add_argument("--url", default="", help="APK 精确下载直链；留空则用 latest 直链")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    apk = Path(args.apk)
    if not apk.is_file():
        raise SystemExit(f"APK 不存在: {apk}")
    data = apk.read_bytes()

    info = {
        "update": True,
        "versionName": args.version_name,
        "versionCode": args.version_code,
        "url": args.url or DEFAULT_RELEASE_URL,
        "sha256": hashlib.sha256(data).hexdigest(),
        "size": len(data),
        "notes": args.notes,
        "kind": "full",
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(info, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"version.json 已生成: {out}")
    print(f"  version={args.version_name} ({args.version_code}) size={info['size']} sha256={info['sha256']}")


if __name__ == "__main__":
    main()
