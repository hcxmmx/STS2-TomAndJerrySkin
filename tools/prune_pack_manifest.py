#!/usr/bin/env python3
"""
Zero-loss pack manifest builder for Hcxmmx_TomAndJerry_Skin.

Traces all animations, VFX, audio, skeleton attachments, and textures actually
referenced by runtime scripts & sts2_presentation.json, writes pruned/rewritten
files to 02_构建产物/ModStaging, and emits pack_manifest.json for PackMod.gd.

Never modifies source assets under 01_制作工程/Godot.
"""

from __future__ import annotations

import json
import pathlib
import re
import sys

MOD_PREFIX = "res://Hcxmmx_TomAndJerry_Skin/"
REWRITE_JSONS = {
    "actor.json",
    "vfx.json",
    "sts2_presentation.json",
    "bindings.json",
    "skill_vfx.json",
}


def rewrite_res_paths(text: str) -> str:
    text = text.replace("res://FencerJerry/", MOD_PREFIX + "FencerJerry/")
    text = text.replace("res://FencerTom/", MOD_PREFIX + "FencerTom/")
    text = text.replace("res://Shared/", MOD_PREFIX + "Shared/")
    return text


def collect_string_literals(
    godot_dir: pathlib.Path, mod_scripts_dir: pathlib.Path
) -> tuple[set[str], dict]:
    pres_path = godot_dir / "Shared/sts2_presentation.json"
    pres = json.loads(pres_path.read_text(encoding="utf-8"))

    used: set[str] = set()

    def walk(obj: object) -> None:
        if isinstance(obj, str):
            used.add(obj)
        elif isinstance(obj, list):
            for x in obj:
                walk(x)
        elif isinstance(obj, dict):
            for k, v in obj.items():
                walk(k)
                walk(v)

    walk(pres)

    # Also include actor idle/fallback clips from bindings.json (e.g. request_action("idle"))
    for char in ("FencerTom", "FencerJerry"):
        bpath = godot_dir / char / "Assets/bindings.json"
        if bpath.exists():
            bdata = json.loads(bpath.read_text(encoding="utf-8"))
            idle_clip = bdata.get("idle", {}).get("clip")
            if isinstance(idle_clip, str) and idle_clip:
                used.add(idle_clip)

    str_pat = re.compile(r'"([^"\r\n\\]*(?:\\.[^"\r\n\\]*)*)"')
    gd_dirs = [
        godot_dir / "Shared",
        godot_dir / "FencerTom/Runtime",
        godot_dir / "FencerJerry/Runtime",
    ]
    for d in gd_dirs:
        if not d.exists():
            continue
        for p in d.rglob("*.gd"):
            txt = p.read_text(encoding="utf-8", errors="ignore")
            for m in str_pat.findall(txt):
                if m:
                    used.add(m)

    cs_files = list(mod_scripts_dir.glob("*.cs")) if mod_scripts_dir.exists() else []
    compat_cs = mod_root / "tests/ModCompatCheck.cs"
    if compat_cs.exists():
        cs_files.append(compat_cs)
    for p in cs_files:
        txt = p.read_text(encoding="utf-8", errors="ignore")
        for m in str_pat.findall(txt):
            if m:
                used.add(m)

    return used, pres


def prune_spine_bundle(
    godot_dir: pathlib.Path,
    staging_dir: pathlib.Path,
    bundle_dir: pathlib.Path,
    keep_anims: list[str],
    entries: list[dict[str, str]],
) -> tuple[int, int]:
    """Prunes a Spine actor/vfx bundle cleanly and appends manifest entries."""
    cat_name = "actor.json" if (bundle_dir / "actor.json").exists() else "vfx.json"
    cat_path = bundle_dir / cat_name
    raw_cat_text = cat_path.read_text(encoding="utf-8")
    cat = json.loads(raw_cat_text)

    used_att_keys: set[str] = set()
    slots = cat.get("skeleton", {}).get("slots", [])
    for sidx, sl in enumerate(slots):
        att = sl.get("attachment")
        if isinstance(att, str) and att:
            used_att_keys.add(f"{sidx}:{att}")

    adir = bundle_dir / "Animations"
    kept_anim_names: set[str] = set()
    for anim_name in keep_anims:
        ap = adir / f"{anim_name}.json"
        if not ap.exists():
            continue
        kept_anim_names.add(anim_name)
        ad = json.loads(ap.read_text(encoding="utf-8"))
        for st in ad.get("slots", []):
            sidx = st.get("slot")
            if sidx is None:
                continue
            for fr in st.get("frames", []):
                val = fr.get("attachment")
                if isinstance(val, str) and val:
                    used_att_keys.add(f"{sidx}:{val}")
        for df in ad.get("deforms", []):
            if isinstance(df.get("key"), str) and df["key"]:
                used_att_keys.add(df["key"])
            elif df.get("slot") is not None and df.get("attachment"):
                used_att_keys.add(f"{df['slot']}:{df['attachment']}")

        rel_anim = ap.relative_to(godot_dir).as_posix()
        entries.append({"vpath": MOD_PREFIX + rel_anim, "src": str(ap)})

    all_atts: dict = cat.get("attachments", {})
    kept_atts = {k: v for k, v in all_atts.items() if k in used_att_keys}

    # Verify texture references
    used_tex_vpaths: set[str] = set()
    for att_val in kept_atts.values():
        if isinstance(att_val, dict):
            tex = att_val.get("texture")
            if isinstance(tex, str) and tex:
                used_tex_vpaths.add(tex)

    pruned_cat = dict(cat)
    pruned_cat["attachments"] = kept_atts
    if isinstance(cat.get("animations"), list):
        pruned_cat["animations"] = [
            a
            for a in cat["animations"]
            if (a.get("name") if isinstance(a, dict) else str(a)) in kept_anim_names
        ]

    rel_cat = cat_path.relative_to(godot_dir).as_posix()
    staged_cat = staging_dir / rel_cat
    staged_cat.parent.mkdir(parents=True, exist_ok=True)
    cat_out_text = rewrite_res_paths(
        json.dumps(pruned_cat, ensure_ascii=False, separators=(",", ":"))
    )
    staged_cat.write_text(cat_out_text, encoding="utf-8")
    entries.append({"vpath": MOD_PREFIX + rel_cat, "src": str(staged_cat)})

    # Add referenced textures
    tdir = bundle_dir / "Textures"
    tex_kept_cnt = 0
    tex_total_cnt = 0
    if tdir.exists():
        # Match by res://<rel_from_godot> (original unrewritten texture path in actor/vfx json)
        for tf in sorted(tdir.glob("*.png")):
            tex_total_cnt += 1
            orig_res = "res://" + tf.relative_to(godot_dir).as_posix()
            if orig_res in used_tex_vpaths:
                rel_tf = tf.relative_to(godot_dir).as_posix()
                entries.append({"vpath": MOD_PREFIX + rel_tf, "src": str(tf)})
                tex_kept_cnt += 1

    # Assert every texture referenced by kept attachments exists on disk & in manifest
    manifest_vpaths = {e["vpath"] for e in entries}
    for orig_res in used_tex_vpaths:
        rewritten = rewrite_res_paths(orig_res)
        if rewritten not in manifest_vpaths:
            raise RuntimeError(
                f"Missing texture in manifest for {bundle_dir}: {orig_res}"
            )

    raw_bytes = sum(
        p.stat().st_size for p in bundle_dir.rglob("*") if p.is_file()
    )
    return raw_bytes, len(kept_anim_names)


def stage_rewritten_file(
    godot_dir: pathlib.Path,
    staging_dir: pathlib.Path,
    src_file: pathlib.Path,
    entries: list[dict[str, str]],
) -> None:
    rel = src_file.relative_to(godot_dir).as_posix()
    txt = rewrite_res_paths(src_file.read_text(encoding="utf-8"))
    dst = staging_dir / rel
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(txt, encoding="utf-8")
    entries.append({"vpath": MOD_PREFIX + rel, "src": str(dst)})


def main() -> int:
    mod_root = pathlib.Path(__file__).resolve().parent.parent
    godot_dir = mod_root / "Godot"
    mod_scripts_dir = mod_root / "Mod/Scripts"
    staging_dir = mod_root / "dist/ModStaging"
    staging_dir.mkdir(parents=True, exist_ok=True)

    used_strings, pres = collect_string_literals(godot_dir, mod_scripts_dir)
    entries: list[dict[str, str]] = []

    # 1. Runtime GDScripts & JSONs under Shared/, FencerTom/, FencerJerry/ (excluding Preview/, LoadingShowcase/, Assets/)
    for base_name in ("FencerJerry", "FencerTom", "Shared"):
        base_dir = godot_dir / base_name
        for p in sorted(base_dir.rglob("*")):
            if not p.is_file():
                continue
            rel_parts = p.relative_to(godot_dir).parts
            if "Preview" in rel_parts or any(pt.startswith(".") for pt in rel_parts):
                continue
            ext = p.suffix.lower()
            if ext == ".gd":
                stage_rewritten_file(godot_dir, staging_dir, p, entries)
            elif "LoadingShowcase" in rel_parts or "Assets" in rel_parts:
                # Handled explicitly below for spine pruning & audio/UI
                if p.name in ("bindings.json", "skill_vfx.json"):
                    stage_rewritten_file(godot_dir, staging_dir, p, entries)
                elif "UI" in rel_parts and ext in (".png", ".ogg", ".json"):
                    rel = p.relative_to(godot_dir).as_posix()
                    entries.append({"vpath": MOD_PREFIX + rel, "src": str(p)})
            elif p.name in REWRITE_JSONS:
                stage_rewritten_file(godot_dir, staging_dir, p, entries)
            elif ext in (".png", ".ogg", ".json"):
                rel = p.relative_to(godot_dir).as_posix()
                entries.append({"vpath": MOD_PREFIX + rel, "src": str(p)})

    # 2. Prune FencerTom & FencerJerry actors, VFX bundles, and audio
    for char in ("FencerTom", "FencerJerry"):
        assets_dir = godot_dir / char / "Assets"
        act = json.loads((assets_dir / "actor.json").read_text(encoding="utf-8"))
        idle_clip = act.get("idle_clip", "")
        all_anims = sorted(p.stem for p in (assets_dir / "Animations").glob("*.json"))
        keep_anims = [a for a in all_anims if a in used_strings or a == idle_clip]
        prune_spine_bundle(godot_dir, staging_dir, assets_dir, keep_anims, entries)

        for vkind in ("common", "skill"):
            vdir = assets_dir / "Vfx" / vkind
            va = sorted(p.stem for p in (vdir / "Animations").glob("*.json"))
            keep_va = [a for a in va if a in used_strings]
            prune_spine_bundle(godot_dir, staging_dir, vdir, keep_va, entries)

        aud_dir = assets_dir / "Audio"
        for og in sorted(aud_dir.glob("*.ogg")):
            if any(og.name in s for s in used_strings):
                rel = og.relative_to(godot_dir).as_posix()
                entries.append({"vpath": MOD_PREFIX + rel, "src": str(og)})

    # 3. LoadingShowcase (keep all showcase clips: born, join, wait_loading1; prune unreferenced attachments/textures)
    ls_root = godot_dir / "Shared/LoadingShowcase"
    for ls_sub in sorted(ls_root.iterdir()):
        if not ls_sub.is_dir():
            continue
        la = sorted(p.stem for p in (ls_sub / "Animations").glob("*.json"))
        prune_spine_bundle(godot_dir, staging_dir, ls_sub, la, entries)

    # Deduplicate while preserving order
    seen_vpaths: set[str] = set()
    deduped: list[dict[str, str]] = []
    for e in entries:
        if e["vpath"] not in seen_vpaths:
            seen_vpaths.add(e["vpath"])
            deduped.append(e)

    # 4. Strict safety check on sts2_presentation.json & critical clips/VFX/SFX
    role_dirs = {
        "jerry": MOD_PREFIX + "FencerJerry/Assets/Animations/",
        "tom": MOD_PREFIX + "FencerTom/Assets/Animations/",
    }

    def check_entry_obj(role_prefix: str, obj: object) -> list[str]:
        errs: list[str] = []
        if isinstance(obj, dict):
            clip = obj.get("clip")
            if isinstance(clip, str) and clip:
                vp = role_prefix + clip + ".json"
                if vp not in seen_vpaths:
                    errs.append(f"Missing clip: {vp}")
            for seg in obj.get("segments", []):
                if isinstance(seg, dict):
                    sc = seg.get("clip")
                    if isinstance(sc, str) and sc:
                        vp = role_prefix + sc + ".json"
                        if vp not in seen_vpaths:
                            errs.append(f"Missing segment clip: {vp}")
                    for vx in seg.get("vfx", []):
                        if isinstance(vx, dict) and vx.get("bundle") and vx.get("anim"):
                            vp = rewrite_res_paths(vx["bundle"]) + "Animations/" + vx["anim"] + ".json"
                            if vp not in seen_vpaths:
                                errs.append(f"Missing VFX anim: {vp}")
            for sfx in obj.get("sfx", []):
                if isinstance(sfx, str) and sfx:
                    vp = rewrite_res_paths(sfx)
                    if vp not in seen_vpaths:
                        errs.append(f"Missing SFX: {vp}")
            for v in obj.values():
                if isinstance(v, (dict, list)):
                    errs.extend(check_entry_obj(role_prefix, v))
        elif isinstance(obj, list):
            for x in obj:
                errs.extend(check_entry_obj(role_prefix, x))
        return errs

    errors: list[str] = []
    for role in ("jerry", "tom"):
        if role in pres:
            errors.extend(check_entry_obj(role_dirs[role], pres[role]))

    for req in (
        MOD_PREFIX + "FencerJerry/Assets/Animations/jerry_idle_bf.json",
        MOD_PREFIX + "FencerJerry/Assets/Animations/jerry_idle.json",
        MOD_PREFIX + "FencerJerry/Assets/Animations/jerry_idle1.json",
        MOD_PREFIX + "FencerTom/Assets/Animations/fencer_tom_idle.json",
        MOD_PREFIX + "Shared/LoadingShowcase/tom_loading/Animations/join.json",
        MOD_PREFIX + "Shared/LoadingShowcase/tom_loading/Animations/born.json",
        MOD_PREFIX + "Shared/LoadingShowcase/tom_loading/Animations/wait_loading1.json",
        MOD_PREFIX + "Shared/LoadingShowcase/jerry_loading/Animations/join.json",
        MOD_PREFIX + "Shared/LoadingShowcase/jerry_loading/Animations/born.json",
        MOD_PREFIX + "Shared/LoadingShowcase/jerry_loading/Animations/wait_loading1.json",
    ):
        if req not in seen_vpaths:
            errors.append(f"Missing required asset: {req}")

    if errors:
        for e in errors:
            print("PRUNE_ERROR:", e, file=sys.stderr)
        return 1

    manifest_path = staging_dir / "pack_manifest.json"
    manifest_path.write_text(
        json.dumps(deduped, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    total_bytes = sum(pathlib.Path(e["src"]).stat().st_size for e in deduped)
    print(
        f"PRUNE_MANIFEST_OK files={len(deduped)} staged_payload={total_bytes / 1024 / 1024:.2f} MB -> {manifest_path}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
