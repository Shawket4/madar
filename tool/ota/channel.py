#!/usr/bin/env python3
"""The channel file the box serves (/updates/<app>/windows/<channel>.json)
from one signed release, for the local server of the Windows end-to-end
test and the release gate. Same shape as the box's (MadarDashboard
downloads/scripts/manifest.py): {"release": <text>, "signature": <hex>}.

    python3 tool/ota/channel.py <release.json> <release.json.sig> <out.json>
"""
import json, sys

release = open(sys.argv[1], "rb").read().decode("utf-8")
sig = open(sys.argv[2]).read().strip()
open(sys.argv[3], "w", encoding="utf-8").write(
    json.dumps({"schema": 1, "release": release, "signature": sig}, ensure_ascii=False))
