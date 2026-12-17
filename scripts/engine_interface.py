"""Check the Swift runtime's function table against Godot's GDExtension export."""
import re


def imports(source):
    # Accept only direct literal loads. A new loader form must not silently
    # disappear from the inventory when EntryPoint.swift changes.
    source = re.sub(r"//[^\n]*|/\*.*?\*/", "", source, flags=re.DOTALL)
    tables = re.findall(r"\bgi\s*=\s*GodotInterface\s*\((.*?)\)\s*}", source, re.DOTALL)
    if len(tables) != 1 or not tables[0].strip():
        raise ValueError("Expected one nonempty gi = GodotInterface(...) initializer")
    fields = tables[0].strip().removesuffix(",").split(",")
    for field in fields:
        match = re.fullmatch(r'\s*\w+\s*:\s*(load|loadOptional)\s*\(\s*"(\w+)"\s*\)\s*', field)
        if not match:
            raise ValueError(f"Expected a literal load or loadOptional for {field.strip()!r}")
        yield match[1] == "load", match[2]
    calls = re.findall(r"(?<![.\w])load(?:Optional)?\s*\(", source)
    if len(calls) != len(fields):
        raise ValueError("Keep all load and loadOptional calls inside the GodotInterface initializer")


def check_imports(source, interface):
    available = {item["name"]: item for item in interface}
    failures = []
    loaded = list(imports(source))
    for required, name in loaded:
        label = f"{'required' if required else 'optional'} {name}"
        if name not in available:
            failures.append(f"{label} is missing from gdextension_interface.json")
        elif "deprecated" in available[name]:
            old = available[name]["deprecated"]
            detail = f"{label} deprecated since {old['since']}"
            if "replace_with" in old:
                detail += f", use {old['replace_with']}"
            elif "message" in old:
                detail += f". {old['message']}"
            failures.append(detail)
    if failures:
        raise ValueError("\n".join(failures))
    count = sum(required for required, _ in loaded)
    return count, len(loaded) - count
