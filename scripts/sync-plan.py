#!/usr/bin/env python3
"""Copies what a folder leaves behind when it is put online (ADR 0106) from a Servera checkout.

    scripts/sync-plan.py ../servera

internal/plan/leave.json is the server's one list; the apps pack by it. vectors.json holds every
packer to the same answers (ServeraTests/FolderPackTests.swift).
"""
import json, pathlib, shutil, sys

plan = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "../servera").resolve() / "internal/plan"
app = pathlib.Path(__file__).resolve().parent.parent
for name, to in {"leave.json": "Servera/Model/Folder/leave.json", "vectors.json": "ServeraTests/vectors.json"}.items():
    json.loads((plan / name).read_text())
    shutil.copy(plan / name, app / to)
    print(to)
