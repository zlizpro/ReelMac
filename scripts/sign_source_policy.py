#!/usr/bin/env python3
"""生成并签名片源策略包（source-policy.json）。

只更新结构化请求入口/字段，不执行远程脚本。签名内容为 payload JSON 字节（紧凑、键排序），
Ed25519 私钥默认 ~/.config/reelmac/source_policy_ed25519.pem 或环境变量 REELMAC_SOURCE_POLICY_KEY。
用法：
  python3 scripts/sign_source_policy.py --version 2 --expires 2027-12-31 \
      --out Sources/GuoDuoKit/Resources/source-policy.json
  python3 scripts/sign_source_policy.py --version 2 --payload-json /tmp/policy.json --out /tmp/signed.json
"""
import argparse
import base64
import datetime
import json
import os
import sys
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

PUBKEY_B64 = "rOH8D4Ek1HgEr1QUy925sLBuPZ6wMvY5+bWGzAIv5yw="


def default_payload(version: int, issued: str, expires: str) -> dict:
    return {
        "schema": 1,
        "version": version,
        "issuedAt": issued,
        "expiresAt": expires,
        "xifan": {
            "baseURL": "https://xifan-api-cn.youlishipin.com",
            "portalPath": "/xifan/drama/portalPage",
            "searchPath": "/xifan/search/getSearchList",
            "detailPath": "/xifan/drama/getDuanjuInfo",
            "versionParam": "2001001",
            "androidVersionCode": "28",
            "userAgent": "Mozilla/5.0",
            "accept": "application/json",
            "mediaUserAgent": "Mozilla/5.0",
            "mediaReferer": "",
        },
        "hema": {
            "baseURL": "https://www.kuaikaw.cn",
            "browsePath": "/browse",
            "dramaPathPrefix": "/drama/",
            "searchPath": "/seo/video/6007",
            "pname": "www.kuaikaw.cn",
            "userAgent": "Mozilla/5.0 (Linux; Android 10; TV) AppleWebKit/537.36 Chrome/120 Safari/537.36",
            "searchUserAgent": "Mozilla/5.0",
            "accept": "text/html",
            "mediaUserAgent": "Mozilla/5.0",
            "mediaReferer": "",
        },
        "xifanTitleConflicts": {
            "xifan:jiuzhou:253\u0000天龙战神": ["爱归良辰"],
        },
    }


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--version", type=int, required=True)
    ap.add_argument("--issued", default=datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))
    ap.add_argument("--expires", default="", help="YYYY-MM-DD 或 ISO8601；留空不过期")
    ap.add_argument("--payload-json", help="自定义 payload JSON 文件（未给字段用默认值）")
    ap.add_argument("--out", required=True)
    ap.add_argument("--key", default=os.environ.get("REELMAC_SOURCE_POLICY_KEY")
                    or str(Path.home() / ".config/reelmac/source_policy_ed25519.pem"))
    args = ap.parse_args()

    payload = default_payload(args.version, args.issued, args.expires or None)
    if args.payload_json:
        custom = json.loads(Path(args.payload_json).read_text())
        for k, v in custom.items():
            if isinstance(v, dict) and isinstance(payload.get(k), dict):
                payload[k].update(v)
            else:
                payload[k] = v
    payload["version"] = args.version
    if args.expires:
        payload["expiresAt"] = args.expires
    if not payload.get("expiresAt"):
        payload["expiresAt"] = None

    raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":"), sort_keys=True).encode("utf-8")
    key = serialization.load_pem_private_key(Path(args.key).read_bytes(), password=None)
    if not isinstance(key, Ed25519PrivateKey):
        raise SystemExit("key is not Ed25519")
    pub = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    if base64.b64encode(pub).decode() != PUBKEY_B64:
        raise SystemExit("私钥与内置公钥不匹配，拒绝签名")
    sig = key.sign(raw)
    key.public_key().verify(sig, raw)
    envelope = {
        "schema": 1,
        "payload": base64.b64encode(raw).decode(),
        "sig": base64.b64encode(sig).decode(),
    }
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(envelope, ensure_ascii=False, indent=2) + "\n")
    print(f"✅ signed source policy v{args.version} -> {out} (payload {len(raw)} bytes)")


if __name__ == "__main__":
    main()
