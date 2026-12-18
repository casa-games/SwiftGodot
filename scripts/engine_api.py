"""Review the exported GDExtension surface independently of the Swift generator."""
import hashlib
import json
import re


def fingerprint(revision, version, api, header, interface):
    if not re.fullmatch(r"[a-f0-9]{40}", revision):
        raise ValueError("Expected a complete lowercase Git revision")
    export = json.loads(api)
    if not export.get("classes") or not header.strip():
        raise ValueError("Expected class declarations and a nonempty C header")
    meta = export["header"]
    if meta["precision"] != "single":
        raise ValueError("The Swift bindings require single precision")
    components = [meta["version_major"], meta["version_minor"]]
    if meta["version_patch"]:
        components.append(meta["version_patch"])
    components += [meta["version_status"], meta["version_build"], revision[:9]]
    expected = ".".join(map(str, components))
    if version != expected:
        raise ValueError(f"Editor reports {version}, expected {expected} for revision {revision}")
    return dict(revision=revision, version=version,
                api_sha256=hashlib.sha256(api).hexdigest(),
                header_sha256=hashlib.sha256(header).hexdigest(),
                interface_sha256=hashlib.sha256(interface).hexdigest())


def symbols(api):
    """Keep signatures and ordered parameters intact. Group overloads with their owner."""
    result = {}

    def add(path, record):
        if path in result:
            raise ValueError(f"Duplicate API symbol {path}")
        # Operators can share a name. Constructors are identified by ordinal.
        members = {"methods", "properties", "signals", "enums", "constants", "members", "values"}
        result[path] = {k: v for k, v in record.items() if k not in members}
        for key in members.intersection(record):
            for entry in record[key]:
                add(f"{path}.{key}.{entry['name']}", entry)

    for section, rows in api.items():
        if section == "header" or section.startswith("builtin_class_"):
            continue
        for row in rows:
            add(f"{section}.{row['name']}", row)
    return result


def changes(before, after):
    old, new = symbols(before), symbols(after)
    added = sorted(new.keys() - old.keys())
    removed = sorted(old.keys() - new.keys())
    changed = {key: {"before": old[key], "after": new[key]}
               for key in sorted(old.keys() & new.keys()) if old[key] != new[key]}
    # Preserve full-export drift, including order and layout changes that are
    # invisible in a name-indexed declaration comparison.
    sections = sorted(key for key in before.keys() | after.keys() if before.get(key) != after.get(key))
    return dict(counts=dict(added=len(added), removed=len(removed), changed=len(changed)),
                sections=sections, added=added, removed=removed, changed=changed)
