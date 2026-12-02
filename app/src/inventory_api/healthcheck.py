"""Tiny healthcheck used by Docker HEALTHCHECK (no curl/wget in the image)."""

import sys
import urllib.request

PORT = 8080


def main() -> int:
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{PORT}/healthz", timeout=3) as r:
            return 0 if r.status == 200 else 1
    except Exception:  # noqa: BLE001
        return 1


if __name__ == "__main__":
    sys.exit(main())
