#!/usr/bin/env python3
"""生成带 Ed25519 签名的 ReelMac Core 更新 Manifest（UPDATE_SPEC v1 + 果多式 sig 扩展）。

用法：
  python3 scripts/sign_core_manifest.py \
    --version 1.5.3 \
    --base-url https://zlizpro.github.io/ReelMac/core/v1.5.3 \
    --arm64 /path/to/liblvguo_core.dylib \
    --notes "修复 xxx" \
    --out dist/core-manifest.json

私钥优先从环境变量 REELMAC_CORE_SIGN_KEY 读取路径，否则使用
~/.config/reelmac/core_ed25519.pem（不入库）。
签名内容（每个架构条目一份）= "version|abiVersion|target|url|sha256|size"。
"""
import argparse
import base64
import datetime
import hashlib
import json
import os
import sys
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

# 与 core/patches/0005-core-update-signature.patch 中 GUODUO_CORE_SIGN_PUBKEY 一致
REELMAC_CORE_PUBKEY_B64 = "n+cezewD638y3+/pXnLUNmNBsY+Wuvn5Gw1k0wKRwWY="


def load_key() -> Ed25519PrivateKey:
    path = os.environ.get("REELMAC_CORE_SIGN_KEY") or str(
        Path.home() / ".config/reelmac/core_ed25519.pem"
    )
    data = Path(path).read_bytes()
    key = serialization.load_pem_private_key(data, password=None)
    if not isinstance(key, Ed25519PrivateKey):
        raise SystemExit(f"私钥不是 Ed25519: {path}")
    pub = key.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw
    )
    if base64.b64encode(pub).decode() != REELMAC_CORE_PUBKEY_B64:
        raise SystemExit("私钥对应的公钥与 core 内置公钥不一致，拒绝签名")
    return key


def sign_payload(version: str, abi: int, target: str, url: str, sha256: str, size: int) -> bytes:
    return f"{version.strip()}|{abi}|{target}|{url.strip()}|{sha256.strip().lower()}|{size}".encode()


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--version", required=True)
    ap.add_argument("--abi", type=int, default=1)
    ap.add_argument("--base-url", required=True,
                    help="CDN 基址；dylib URL = <base-url>/core-v<version>/<target>/liblvguo_core.dylib")
    ap.add_argument("--arm64", help="macos-aarch64 liblvguo_core.dylib 路径")
    ap.add_argument("--x64", help="macos-x86_64 liblvguo_core.dylib 路径")
    ap.add_argument("--notes", default="")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    key = load_key()
    artifacts = {}
    for target, path in (("macos-aarch64", args.arm64), ("macos-x86_64", args.x64)):
        if not path:
            continue
        p = Path(path)
        if not p.is_file():
            raise SystemExit(f"找不到 dylib: {p}")
        data = p.read_bytes()
        sha = hashlib.sha256(data).hexdigest()
        size = len(data)
        base = args.base_url.rstrip("/")
        url = f"{base}/core-v{args.version}/{target}/liblvguo_core.dylib"
        payload = sign_payload(args.version, args.abi, target, url, sha, size)
        sig = key.sign(payload)
        # 发布前自验
        key.public_key().verify(sig, payload)
        artifacts[target] = {
            "filename": "liblvguo_core.dylib",
            "url": url,
            "sha256": sha,
            "size": size,
            "sig": base64.b64encode(sig).decode(),
        }
    if not artifacts:
        raise SystemExit("至少需要 --arm64 或 --x64 之一")

    manifest = {
        "schema": 1,
        "abiVersion": args.abi,
        "version": args.version,
        "notes": args.notes,
        "publishedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "update": True,
        "artifacts": artifacts,
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    print(f"✅ 已写入签名清单: {out} ({list(artifacts.keys())})")


if __name__ == "__main__":
    main()
