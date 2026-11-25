using System;
using System.Linq;
using System.Threading.Tasks;
using Godot;
using HarmonyLib;
using MegaCrit.Sts2.Core.Entities.Players;
using MegaCrit.Sts2.Core.Models;
using MegaCrit.Sts2.Core.Nodes.Screens.CharacterSelect;
using MegaCrit.sts2.Core.Nodes.TopBar;

namespace Hcxmmx.TomAndJerryMod.Scripts;

internal static class TomJerrySelectBackground
{
    public const string BgRootName = "TomJerry_SelectBgRoot";

    public static void HideFromHost(Control? bgContainer)
    {
        var host = bgContainer?.GetParent<Control>();
        var stage = host?.GetNodeOrNull<Control>(BgRootName);
        if (stage != null)
        {
            stage.Call("activate", false);
            stage.Hide();
        }
        bgContainer?.Show();
    }

    public static void ApplyToHost(Control? bgContainer, bool playSfx = false)
    {
        if (bgContainer == null) return;

        var host = bgContainer.GetParent<Control>() ?? bgContainer;
        bgContainer.Hide();
        host.GetNodeOrNull<CanvasItem>("StaticBg")?.Hide();

        var stage = host.GetNodeOrNull<Control>(BgRootName);
        if (stage == null)
        {
            var script = TomJerryGlobals.LoadSelectStageScript();
            if (script == null)
            {
                GD.PushWarning($"[TomJerry] Missing SelectStage script: {TomJerryGlobals.SelectStageScriptPath}");
                return;
            }

            stage = script.New().AsGodotObject() as Control;
            if (stage == null)
            {
                stage = new Control();
                stage.SetScript(script);
            }

            stage.Name = BgRootName;
            host.AddChild(stage);
        }

        stage.SetAnchorsAndOffsetsPreset(Control.LayoutPreset.FullRect);
        if (!ReferenceEquals(host, bgContainer))
            host.MoveChild(stage, bgContainer.GetIndex() + 1);
        stage.Call("set_volume_linear", TomJerryGlobals.CurrentSfxLinearVolume);
        stage.Call("activate", true);
        if (playSfx)
            stage.Call("play_select_sfx");
    }

    public static void ReplaceNecrobinderTextures(Node node, Texture2D? icon, Texture2D? outline)
    {
        if (node is TextureRect tr)
        {
            var path = tr.Texture?.ResourcePath?.ToLowerInvariant() ?? "";
            if (path.Contains("necrobinder", StringComparison.Ordinal))
            {
                if (path.EndsWith("_outline.png", StringComparison.Ordinal))
                {
                    if (outline != null) tr.Texture = outline;
                }
                else
                {
                    if (icon != null) tr.Texture = icon;
                }
            }
        }

        foreach (Node child in node.GetChildren())
            ReplaceNecrobinderTextures(child, icon, outline);
    }
}

[HarmonyPatch(typeof(NCharacterSelectScreen), "SelectCharacter")]
internal static class NCharacterSelectScreen_SelectCharacter_Patch
{
    public static void ApplyCharacterSelectVisuals(NCharacterSelectScreen screen, CharacterModel? characterModel, bool playSfx)
    {
        var entryName = TomJerryGlobals.GetCharacterEntry(characterModel);
        var instanceTraverse = Traverse.Create(screen);
        var bgContainer = instanceTraverse.Field("_bgContainer").GetValue<Control>();

        if (!string.Equals(entryName, TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
        {
            TomJerrySelectBackground.HideFromHost(bgContainer);
            return;
        }

        TomJerrySelectBackground.ApplyToHost(bgContainer, playSfx);

        var nameLabel = instanceTraverse.Field("_name").GetValue();
        if (nameLabel != null)
            Traverse.Create(nameLabel).Method("SetTextAutoSize", new object[] { TomJerryGlobals.CharacterDisplayName }).GetValue();

        var descLabel = instanceTraverse.Field("_description").GetValue<RichTextLabel>();
        if (descLabel != null)
            descLabel.Text = TomJerryGlobals.CharacterDescription;
    }

    private static void Postfix(NCharacterSelectScreen __instance, object[] __args)
    {
        var characterModel = __args.OfType<CharacterModel>().FirstOrDefault()
            ?? __args.OfType<NCharacterSelectButton>().FirstOrDefault()?.Character;
        ApplyCharacterSelectVisuals(__instance, characterModel, true);
    }
}

[HarmonyPatch(typeof(NCharacterSelectScreen), "DoRandomCharacterChange")]
internal static class NCharacterSelectScreen_DoRandomCharacterChange_Patch
{
    private static bool Prepare() =>
        AccessTools.DeclaredMethod(typeof(NCharacterSelectScreen), "DoRandomCharacterChange") != null;

    private static void Postfix(NCharacterSelectScreen __instance, Player __0, ref Task __result)
    {
        __result = RefreshAfter(__result, __instance, __0);
    }

    private static async Task RefreshAfter(Task originalTask, NCharacterSelectScreen screen, Player? player)
    {
        await originalTask;
        if (GodotObject.IsInstanceValid(screen) && screen.IsInsideTree())
            NCharacterSelectScreen_SelectCharacter_Patch.ApplyCharacterSelectVisuals(screen, player?.Character, true);
    }
}

[HarmonyPatch(typeof(NCharacterSelectScreen), "OnLocalCharacterChangedForRandom")]
internal static class NCharacterSelectScreen_OnLocalCharacterChangedForRandom_Patch
{
    private static bool Prepare() =>
        AccessTools.DeclaredMethod(typeof(NCharacterSelectScreen), "OnLocalCharacterChangedForRandom") != null;

    private static void Postfix(NCharacterSelectScreen __instance, CharacterModel characterModel)
    {
        if (GodotObject.IsInstanceValid(__instance) && __instance.IsInsideTree())
            NCharacterSelectScreen_SelectCharacter_Patch.ApplyCharacterSelectVisuals(__instance, characterModel, true);
    }
}

[HarmonyPatch(typeof(NTopBarPortrait), "Initialize")]
internal static class NTopBarPortrait_Initialize_Patch
{
    private static void Postfix(NTopBarPortrait __instance, Player player)
    {
        var entryName = TomJerryGlobals.GetCharacterEntry(player?.Character);
        if (!string.Equals(entryName, TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
            return;

        TomJerrySelectBackground.ReplaceNecrobinderTextures(
            __instance,
            TomJerryGlobals.AvatarIconTexture,
            TomJerryGlobals.AvatarOutlineTexture);
    }
}

[HarmonyPatch(typeof(NMultiplayerLoadGameScreen), "AfterMultiplayerStarted")]
internal static class NMultiplayerLoadGameScreen_AfterMultiplayerStarted_Patch
{
    private static void Postfix(NMultiplayerLoadGameScreen __instance)
    {
        try
        {
            var instanceTraverse = Traverse.Create(__instance);
            var bgContainer = instanceTraverse.Field("_bgContainer").GetValue<Control>();
            bool isLocalNecro = bgContainer?.GetNodeOrNull<Control>("NECROBINDER_bg") != null;
            if (!isLocalNecro)
            {
                TomJerrySelectBackground.HideFromHost(bgContainer);
                return;
            }

            TomJerrySelectBackground.ApplyToHost(bgContainer, true);

            var nameLabel = instanceTraverse.Field("_name").GetValue();
            if (nameLabel != null)
                Traverse.Create(nameLabel).Method("SetTextAutoSize", new object[] { TomJerryGlobals.CharacterDisplayName }).GetValue();
        }
        catch (Exception ex)
        {
            GD.PushWarning($"[TomJerry] Multiplayer load background: {ex.Message}");
        }
    }
}
