#!/usr/bin/env python3
"""给 Flutter SDK 内嵌的 gradle 工程换成 Maven 镜像仓库。

背景
----
`packages/flutter_tools/gradle` 是一个独立构建（通过 includeBuild 引入），它有自己的
settings.gradle.kts，内容只有：

    dependencyResolutionManagement {
        repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
        repositories { google(); mavenCentral() }
    }

里面**没有** pluginManagement 块，所以 `kotlin("jvm")` / `kotlin-dsl` 这类插件走的是
Gradle 的隐式插件门户（https://plugins.gradle.org/m2），而该门户会把请求 302 到
repo.maven.apache.org。GitHub 共享 Runner 的出口 IP 经常被 Maven Central 判 429，
于是 `flutter build apk` 在配置阶段就失败，仓库级（android/settings.gradle.kts）
的镜像配置管不到这个内嵌构建。

做法
----
1. 在该 settings 文件最前面插入 pluginManagement，镜像优先、官方门户兜底；
2. 把 dependencyResolutionManagement 里的 mavenCentral() 换成 Google 的 Maven Central
   镜像 + 阿里云公共仓库；
3. google() 保留（dl.google.com 是 Google 自家 CDN，不做限流）。

脚本是幂等的：已经改过就直接跳过。
"""

from __future__ import annotations

import argparse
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


def patch(settings: pathlib.Path) -> str:
    text = settings.read_text(encoding="utf-8")
    if MARKER in text:
        return "already patched"
    if "mavenCentral()" not in text and "repositories" not in text:
        return "no repositories block, skipped"

    # 逐行替换，保留原有缩进，避免生成参差不齐的 settings 文件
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

    settings.write_text(PLUGIN_MANAGEMENT + body, encoding="utf-8")
    return "patched"


def resolve_root(explicit: str | None) -> pathlib.Path:
    if explicit:
        return pathlib.Path(explicit)
    import os

    env = os.environ.get("FLUTTER_ROOT", "").strip()
    if env and (pathlib.Path(env) / "packages/flutter_tools/gradle").is_dir():
        return pathlib.Path(env)
    raise SystemExit("未找到 Flutter SDK，请通过 --flutter-root 指定，或设置 FLUTTER_ROOT")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--flutter-root", default=None)
    args = ap.parse_args()

    root = resolve_root(args.flutter_root)
    settings = root / "packages/flutter_tools/gradle/settings.gradle.kts"
    if not settings.is_file():
        print(f"[skip] 未找到 {settings}", file=sys.stderr)
        return 1

    state = patch(settings)
    print(f"[gradle-mirror] {state}: {settings}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
