"""Check source phrases locally and the actual app bundle when passed by CI."""
import json
import plistlib
import re
import sys
from pathlib import Path

source = Path(__file__).resolve().parents[1] / "App"
swift = (source / "AgentIntent.swift").read_text()
token = "${applicationName}"
phrases = {text.replace(r"\(.applicationName)", token)
           for text in re.findall(r'"([^"]*\\\(\.applicationName\)[^"]*)"', swift)}


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def strings(path):
    data = path.read_bytes()
    if data.startswith((b"bplist", b"<?xml")):
        return plistlib.loads(data)
    text = data.decode("utf-16" if data.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8")
    entries = re.findall(r'^"([^"]+)"\s*=\s*"([^"]+)";', text, re.M)
    require(len(entries) == len(dict(entries)), f"Duplicate keys in {path}")
    return dict(entries)


def check_locales(root):
    for locale, test in [("en", "Test"), ("de", "Teste")]:
        directory = root / f"{locale}.lproj"
        table = strings(directory / "AppShortcuts.strings")
        require(set(table) == phrases, f"{directory}: phrase keys differ from provider")
        require(all(p.count(token) == 1 for p in table.values()), f"{directory}: invalid placeholder")
        require(table.get("Test " + token) == test + " " + token, f"{directory}: missing test phrase")
        local = strings(directory / "Localizable.strings")
        for key in ["Test Edge Agent", "Run Edge Agent", "Edge Agent is responding.",
                    "Command", "What can I do for you?", "Echo Edge Agent", "Synthetic input",
                    "Diagnostic Console", "Copy Logs", "Clear Logs", "Run Agent",
                    "Type or dictate a command", "Save Reminder", "Response", "Selected tool", "Execution time"]:
            require(local.get(key), f"{directory}: missing {key}")
        print(locale, sorted(table.values()))


check_locales(source)
if len(sys.argv) > 1:
    app = Path(sys.argv[1])
    metadata = app / "Metadata.appintents" / "extract.actionsdata"
    require(metadata.is_file() and metadata.stat().st_size, f"Missing or empty {metadata}")
    data = metadata.read_bytes()
    print(f"Extracted App Intents metadata ({len(data)} bytes)")
    try:
        payload = json.loads(data)
    except (UnicodeDecodeError, json.JSONDecodeError):
        print("::warning::Opaque metadata format. Verify all three actions in Shortcuts.")
    else:
        identifiers = set(re.findall(r"\b\w+Intent\b", json.dumps(payload)))
        for name in ("AgentIntent", "TestEdgeAgentIntent", "EchoEdgeAgentIntent"):
            require(name in identifiers, f"{name} missing from extracted metadata")
    check_locales(app)
