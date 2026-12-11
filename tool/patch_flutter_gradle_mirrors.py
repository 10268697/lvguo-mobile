#!/usr/bin/env python3
"""把 Flutter SDK 内嵌 gradle 工程里的 Maven 仓库换成镜像。

背景
----
`packages/flutter_tools/gradle` 是一个独立构建（includeBuild 引入），它自己声明了仓库：

  settings.gradle.kts
      dependencyResolutionManagement {
          repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
          repositories { google(); mavenCentral() }
      }
      —— 且没有 pluginManagement 块，所以 kotlin-dsl / kotlin("jvm") 这类插件
         走 Gradle 隐式插件门户（plugins.gradle.org），该门户会 302 到
         repo.maven.apache.org。

  resolve_dependencies.gradle.kts
      repositories { google(); mavenCentral(); maven(flutter storage) }

GitHub 共享 Runner 的出口 IP 经常被 Maven Central 判 429，于是 `flutter build apk`
在配置阶段就失败，而 android/settings.gradle.kts 里的镜像配置管不到这些文件。

做法
----
1. settings.gradle.kts：最前面插入 pluginManagement（镜像优先、门户兜底），
   并把 mavenCentral() 换成 Google Maven Central 镜像 + 阿里云公共仓库；
2. resolve_dependencies.gradle.kts：只替换 mavenCentral()；
3. google() 保留 —— dl.google.com 是 Google 自家 CDN，不做限流。

脚本幂等：已改过的文件直接跳过。
"""

from __future__ import annotations

import argparse
import os
import pathlib
import sys

MARKER = "maven.aliyun.com/repository/gradle-plugin"

CENTRAL_MIRRORS = [
    "https://maven-central.storage-download.googleapis.com/maven2",
    "https://maven.aliyun.com/repository/public",
]

PLUGIN_MANAGEMENT = """pluginManagement {
    repositories {
        maven("https://maven.aliyun.com/repository/gradle-plugin")
        maven("https://maven-central.storage-download.googleapis.com/maven2")
        maven("https://maven.aliyun.com/repository/public")
        google()
        gradlePluginPortal()
    }
}

"""


def replace_central(text: str) -> str:
    """把 mavenCentral() 逐行替换成镜像，保留原缩进。"""
    lines: list[str] = []
    for line in text.splitlines():
        if line.strip() == "mavenCentral()":
            indent = line[: len(line) - len(line.lstrip())]
            lines.extend(f'{indent}maven("{u}")' for u in CENTRAL_MIRRORS)
        else:
            lines.append(line)
    body = "\n".join(lines)
    if text.endswith("\n"):
        body += "\n"
    return body


def patch_settings(path: pathlib.Path) -> str:
    text = path.read_text(encoding="utf-8")
    if MARKER in text:
        return "already patched"
    if "repositories" not in text:
        return "no repositories block, skipped"
    path.write_text(PLUGIN_MANAGEMENT + replace_central(text), encoding="utf-8")
    return "patched"


def patch_repositories_only(path: pathlib.Path) -> str:
    text = path.read_text(encoding="utf-8")
    if "maven-central.storage-download.googleapis.com" in text:
        return "already patched"
    if "mavenCentral()" not in text:
        return "nothing to do"
    path.write_text(replace_central(text), encoding="utf-8")
    return "patched"


def resolve_root(explicit: str | None) -> pathlib.Path:
    if explicit:
        return pathlib.Path(explicit)
    env = os.environ.get("FLUTTER_ROOT", "").strip()
    if env and (pathlib.Path(env) / "packages/flutter_tools/gradle").is_dir():
        return pathlib.Path(env)
    raise SystemExit("未找到 Flutter SDK，请通过 --flutter-root 指定，或设置 FLUTTER_ROOT")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--flutter-root", default=None)
    args = ap.parse_args()

    gradle_dir = resolve_root(args.flutter_root) / "packages/flutter_tools/gradle"
    if not gradle_dir.is_dir():
        print(f"[skip] 未找到 {gradle_dir}", file=sys.stderr)
        return 1

    targets = [
        (gradle_dir / "settings.gradle.kts", patch_settings),
        (gradle_dir / "resolve_dependencies.gradle.kts", patch_repositories_only),
    ]
    for path, fn in targets:
        if not path.is_file():
            print(f"[gradle-mirror] 跳过（不存在）: {path.name}")
            continue
        print(f"[gradle-mirror] {fn(path)}: {path.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
