using Godot.Bridge;
using HarmonyLib;
using MegaCrit.Sts2.Core.Logging;
using MegaCrit.Sts2.Core.Modding;

namespace Hcxmmx.TomAndJerryMod.Scripts;

[ModInitializer(nameof(Init))]
public class Entry
{
    public static void Init()
    {
        var harmony = new Harmony(TomJerryGlobals.HarmonyId);
        harmony.PatchAll(typeof(Entry).Assembly);
        SkinChangerCompat.EnsurePreviewPatchApplied(harmony);
        ScriptManagerBridge.LookupScriptsInAssembly(typeof(Entry).Assembly);
        Log.Info("Tom & Jerry Skin Mod initialized successfully!");
    }
}
