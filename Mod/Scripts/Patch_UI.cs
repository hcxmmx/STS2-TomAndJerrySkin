using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using Godot;
using HarmonyLib;
using MegaCrit.Sts2.Core.Entities.Players;
using MegaCrit.Sts2.Core.Localization;
using MegaCrit.Sts2.Core.Models;
using MegaCrit.Sts2.Core.Nodes.Screens.CharacterSelect;
using MegaCrit.sts2.Core.Nodes.TopBar;

namespace Hcxmmx.TomAndJerryMod.Scripts;

internal static class TomJerrySelectBackground
{
    public const string BgRootName = "TomJerry_SelectBgRoot";

    internal static Type? BlitzScreenType => AccessTools.TypeByName("MegaCrit.Sts2.Core.Nodes.Screens.Blitz.NBlitzScreen");
    internal static Type? DreadScreenType => AccessTools.TypeByName("MegaCrit.Sts2.Core.Nodes.Screens.Dread.NDreadScreen");

    internal static CharacterModel ResolveDreadCharacter(Control screen, CharacterModel requested)
    {
        if (!string.Equals(requested.Id.Entry, "ROTATING_CHARACTER", StringComparison.OrdinalIgnoreCase))
            return requested;
        var t = Traverse.Create(screen);
        return t.Field("_rotatingDisplayCharacterOverride").GetValue<CharacterModel>()
            ?? t.Field("_rotatingCharacter").GetValue<CharacterModel>()
            ?? requested;
    }

    internal static void ApplyDreadName(Control dreadScreen, CharacterModel requestedModel, string customName)
    {
        try
        {
            var nameText = Traverse.Create(dreadScreen).Field("_nameText").GetValue();
            if (nameText == null) return;
            string displayText = customName;
            if (string.Equals(requestedModel.Id.Entry, "ROTATING_CHARACTER", StringComparison.OrdinalIgnoreCase))
            {
                var loc = new LocString("main_menu_ui", "DREAD_ROTATION_CHARACTER");
                loc.Add("CharacterName", customName);
                displayText = loc.GetFormattedText();
            }
            string upper = displayText.ToUpper();
            var nt = Traverse.Create(nameText);
            var nameLabel = nt.Field("_nameLabel").GetValue<RichTextLabel>();
            var shadowLabel = nt.Field("_shadowLabel").GetValue<RichTextLabel>();
            if (nameLabel == null || shadowLabel == null) return;
            var nameEffect = nt.Field("_nameEffect").GetValue();
            if (nameEffect != null)
            {
                var font = nameLabel.GetThemeFont(new StringName("normal_font"), "RichTextLabel");
                var fontSize = nameLabel.GetThemeFontSize(new StringName("normal_font_size"), "RichTextLabel");
                float center = nt.Method("GetTextCenterGlyphIndex", new object[] { upper, font, fontSize }).GetValue<float>();
                Traverse.Create(nameEffect).Property("CenterCharacter").SetValue(center);
            }
            string banner = "[ancient_banner]" + upper + "[/ancient_banner]";
            nameLabel.Text = banner;
            shadowLabel.Text = banner;
        }
        catch (Exception ex) { GD.PushWarning($"[TomJerry] DreadName: {ex.Message}"); }
    }

    public static void HideFromHost(Control? bgContainer)
    {
        Node? host = bgContainer?.GetParent();
        var stage = host?.GetNodeOrNull<Control>(BgRootName);
        if (stage != null && stage.Visible)
        {
            stage.Call("activate", false);
            stage.Hide();
            bgContainer?.Show();
        }
    }

    public static void ApplyToHost(Control? bgContainer, bool playSfx = false)
    {
        if (bgContainer == null) return;

        Node host = bgContainer.GetParent() ?? bgContainer;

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

        bgContainer.Hide();
        host.GetNodeOrNull<CanvasItem>("StaticBg")?.Hide();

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

[HarmonyPatch]
internal static class NCharacterSelectScreen_SelectCharacter_Patch
{
    private static IEnumerable<MethodBase> TargetMethods()
    {
        var standard = AccessTools.DeclaredMethod(typeof(NCharacterSelectScreen), nameof(NCharacterSelectScreen.SelectCharacter));
        if (standard != null) yield return standard;
        if (TomJerrySelectBackground.BlitzScreenType is { } blitzType)
        {
            var blitz = AccessTools.DeclaredMethod(blitzType, "SelectCharacter");
            if (blitz != null) yield return blitz;
        }
    }

    public static void ApplyCharacterSelectVisuals(Control screen, CharacterModel? characterModel, bool playSfx)
    {
        var entryName = TomJerryGlobals.GetCharacterEntry(characterModel);
        var instanceTraverse = Traverse.Create(screen);
        var bgContainer = instanceTraverse.Field("_bgContainer").GetValue<Control>();

        if (!string.Equals(entryName, TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
        {
            TomJerrySelectBackground.HideFromHost(bgContainer);
            return;
        }

        TomJerryGlobals.EnsureWarmupStarted(screen);
        TomJerrySelectBackground.ApplyToHost(bgContainer, playSfx);

        var nameLabel = instanceTraverse.Field("_name").GetValue();
        if (nameLabel != null)
            Traverse.Create(nameLabel).Method("SetTextAutoSize", new object[] { TomJerryGlobals.CharacterDisplayName }).GetValue();

        var descLabel = instanceTraverse.Field("_description").GetValue<RichTextLabel>();
        if (descLabel != null)
            descLabel.Text = TomJerryGlobals.CharacterDescription;
    }

    private static void Postfix(Control __instance, object[] __args)
    {
        SkinChangerCompat.EnsurePreviewPatchApplied();
        var button = __args.OfType<NCharacterSelectButton>().FirstOrDefault();
        if (button is { IsLocked: true } or { IsRandom: true })
        {
            TomJerrySelectBackground.HideFromHost(Traverse.Create(__instance).Field("_bgContainer").GetValue<Control>());
            return;
        }
        var characterModel = __args.OfType<CharacterModel>().FirstOrDefault() ?? button?.Character;
        ApplyCharacterSelectVisuals(__instance, characterModel, true);
    }
}

[HarmonyPatch]
internal static class NCharacterSelectScreen_DoRandomCharacterChange_Patch
{
    private static bool Prepare() => TargetMethods().Any();

    private static IEnumerable<MethodBase> TargetMethods()
    {
        var standard = AccessTools.DeclaredMethod(typeof(NCharacterSelectScreen), "DoRandomCharacterChange");
        if (standard != null) yield return standard;
        if (TomJerrySelectBackground.BlitzScreenType is { } blitzType)
        {
            var blitz = AccessTools.DeclaredMethod(blitzType, "DoRandomCharacterChange");
            if (blitz != null) yield return blitz;
        }
    }

    private static void Postfix(Control __instance, Player __0)
    {
        if (GodotObject.IsInstanceValid(__instance) && __instance.IsInsideTree() && __0 != null)
            NCharacterSelectScreen_SelectCharacter_Patch.ApplyCharacterSelectVisuals(__instance, __0.Character, true);
    }
}

[HarmonyPatch]
internal static class NCharacterSelectScreen_OnLocalCharacterChangedForRandom_Patch
{
    private static bool Prepare() => TargetMethods().Any();

    private static IEnumerable<MethodBase> TargetMethods()
    {
        var standard = AccessTools.DeclaredMethod(typeof(NCharacterSelectScreen), "OnLocalCharacterChangedForRandom");
        if (standard != null) yield return standard;
        if (TomJerrySelectBackground.BlitzScreenType is { } blitzType)
        {
            var blitz = AccessTools.DeclaredMethod(blitzType, "OnLocalCharacterChangedForRandom");
            if (blitz != null) yield return blitz;
        }
    }

    private static void Postfix(Control __instance, CharacterModel characterModel)
    {
        if (GodotObject.IsInstanceValid(__instance) && __instance.IsInsideTree())
            NCharacterSelectScreen_SelectCharacter_Patch.ApplyCharacterSelectVisuals(__instance, characterModel, true);
    }
}

[HarmonyPatch]
internal static class NDreadScreen_SetSelectedCharacterVisuals_Patch
{
    private static bool Prepare() => TargetMethod() != null;

    private static MethodBase? TargetMethod() =>
        TomJerrySelectBackground.DreadScreenType is { } t
            ? AccessTools.DeclaredMethod(t, "SetSelectedCharacterVisuals", new[] { typeof(CharacterModel) })
            : null;

    private static void Prefix(Control __instance)
    {
        SkinChangerCompat.EnsurePreviewPatchApplied();
        var bgContainer = Traverse.Create(__instance).Field("_bgContainer").GetValue<Control>();
        TomJerrySelectBackground.HideFromHost(bgContainer);
    }

    private static void Postfix(Control __instance, CharacterModel __0)
    {
        var effective = TomJerrySelectBackground.ResolveDreadCharacter(__instance, __0);
        var entryName = TomJerryGlobals.GetCharacterEntry(effective);
        var bgContainer = Traverse.Create(__instance).Field("_bgContainer").GetValue<Control>();
        if (!string.Equals(entryName, TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
        {
            TomJerrySelectBackground.HideFromHost(bgContainer);
            return;
        }

        TomJerrySelectBackground.ApplyToHost(bgContainer, playSfx: false);
        TomJerrySelectBackground.ApplyDreadName(__instance, __0, TomJerryGlobals.CharacterDisplayName);
    }
}

[HarmonyPatch]
internal static class NSelectScreens_OnSubmenuClosed_Patch
{
    private static bool Prepare() => TargetMethods().Any();

    private static IEnumerable<MethodBase> TargetMethods()
    {
        var standard = AccessTools.DeclaredMethod(typeof(NCharacterSelectScreen), nameof(NCharacterSelectScreen.OnSubmenuClosed));
        if (standard != null) yield return standard;
        if (TomJerrySelectBackground.BlitzScreenType is { } blitzType)
        {
            var blitz = AccessTools.DeclaredMethod(blitzType, "OnSubmenuClosed");
            if (blitz != null) yield return blitz;
        }
        if (TomJerrySelectBackground.DreadScreenType is { } dreadType)
        {
            var dread = AccessTools.DeclaredMethod(dreadType, "OnSubmenuClosed");
            if (dread != null) yield return dread;
        }
    }

    private static void Prefix(Control __instance)
    {
        SkinChangerCompat.EnsurePreviewPatchApplied();
        var bgContainer = Traverse.Create(__instance).Field("_bgContainer").GetValue<Control>();
        TomJerrySelectBackground.HideFromHost(bgContainer);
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
