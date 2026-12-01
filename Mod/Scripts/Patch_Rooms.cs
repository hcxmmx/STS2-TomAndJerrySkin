using System;
using System.Collections;
using System.Linq;
using Godot;
using HarmonyLib;
using MegaCrit.Sts2.Core.Nodes.Combat;
using MegaCrit.Sts2.Core.Nodes.Events.Custom;
using MegaCrit.Sts2.Core.Nodes.Rooms;

namespace Hcxmmx.TomAndJerryMod.Scripts;

internal static class RoomVisualHelper
{
    public static string ExtractCharacterId(object? player)
    {
        if (player == null) return "";
        var pTrav = Traverse.Create(player);
        var character = pTrav.Property("Character").GetValue() ?? pTrav.Field("Character").GetValue();
        return TomJerryGlobals.GetCharacterEntry(character) ?? "";
    }

    public static Godot.Collections.Array BuildSnackGroups(params string[][] groups)
    {
        var outer = new Godot.Collections.Array();
        foreach (var group in groups)
        {
            var inner = new Godot.Collections.Array();
            foreach (var clip in group) inner.Add(clip);
            outer.Add(inner);
        }
        return outer;
    }

    public static void SetRestOriginalAlpha(Control container, float alpha, bool includeNecro = true, bool includeOsty = true)
    {
        if (!includeNecro && !includeOsty)
            return;
        foreach (Node child in container.GetChildren())
        {
            if (child.Name.ToString().StartsWith("TomJerryCamp", StringComparison.Ordinal))
                continue;
            var necro = child.GetNodeOrNull<CanvasItem>("Necro");
            var osty = child.GetNodeOrNull<CanvasItem>("Osty");
            if (necro != null || osty != null)
            {
                if (includeNecro && necro != null) necro.Modulate = new Color(1f, 1f, 1f, alpha);
                if (includeOsty && osty != null) osty.Modulate = new Color(1f, 1f, 1f, alpha);
            }
            else if (child is CanvasItem canvasItem && (alpha > 0.5f || (includeNecro && includeOsty)))
            {
                canvasItem.Modulate = new Color(1f, 1f, 1f, alpha);
            }
        }
    }
}

[HarmonyPatch(typeof(NMerchantRoom), nameof(NMerchantRoom._Ready))]
internal static class NMerchantRoom_Ready_TomJerry_Patch
{
    private static void Postfix(NMerchantRoom __instance)
    {
        TomJerryGlobals.IsInShop = true;
        var players = Traverse.Create(__instance).Field("_players").GetValue<IList>();
        var playerVisuals = Traverse.Create(__instance).Field("_playerVisuals").GetValue<IList>();
        if (players == null || playerVisuals == null || players.Count != playerVisuals.Count) return;

        var container = __instance.GetNodeOrNull<Control>("%CharacterContainer");
        if (container == null) return;

        for (int i = 0; i < players.Count; i++)
        {
            if (!string.Equals(RoomVisualHelper.ExtractCharacterId(players[i]), TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
                continue;
            if (playerVisuals[i] is not Node2D targetChild) continue;
            targetChild.Hide();

            string nodeName = $"TomJerryShop_{i}";
            var shopNode = container.GetNodeOrNull<Node2D>(nodeName);
            if (shopNode == null)
            {
                shopNode = TomJerryGlobals.AttachCombatActor(
                    container, nodeName, "jerry", TomJerryGlobals.JerryBaseScale, 0f, false, false);
            }
            if (shopNode == null) continue;

            shopNode.Position = targetChild.Position;
            shopNode.Call("play_clip_only", TomJerryGlobals.MerchantIdleClip, true);
        }
    }
}

[HarmonyPatch(typeof(NMerchantRoom), "_ExitTree")]
internal static class NMerchantRoom_ExitTree_TomJerry_Patch
{
    private static void Prefix(NMerchantRoom __instance)
    {
        TomJerryGlobals.IsInShop = false;
        var playerVisuals = Traverse.Create(__instance).Field("_playerVisuals").GetValue<IList>();
        if (playerVisuals != null)
        {
            foreach (var child in playerVisuals)
            {
                if (child is CanvasItem canvasItem) canvasItem.Show();
            }
        }

        var container = __instance.GetNodeOrNull<Control>("%CharacterContainer");
        if (container == null) return;
        foreach (Node child in container.GetChildren())
        {
            if (child.Name.ToString().StartsWith("TomJerryShop_", StringComparison.Ordinal))
                child.QueueFree();
        }
    }
}

[HarmonyPatch(typeof(NFakeMerchant), nameof(NFakeMerchant._Ready))]
internal static class NFakeMerchant_Ready_TomJerry_Patch
{
    private const string FakeShopNodeName = "TomJerryFakeShop";

    private static void SetOriginalVisualBodyAlpha(NCreatureVisuals visuals, float alpha)
    {
        bool found = false;
        var body = visuals.GetNodeOrNull<Node2D>("%Visuals");
        if (body != null)
        {
            var c = body.Modulate;
            c.A = alpha;
            body.Modulate = c;
            found = true;
        }
        foreach (Node child in visuals.GetChildren())
        {
            if (child is Node2D n2d && (n2d.GetClass() == "SpineSprite" || string.Equals(n2d.Name.ToString(), "Visuals", StringComparison.Ordinal)))
            {
                var c = n2d.Modulate;
                c.A = alpha;
                n2d.Modulate = c;
                found = true;
            }
        }
        if (!found)
        {
            var c = visuals.Modulate;
            c.A = alpha;
            visuals.Modulate = c;
        }
    }

    private static void Postfix(NFakeMerchant __instance)
    {
        TomJerryGlobals.IsInShop = true;
        var container = __instance.GetNodeOrNull<Control>("%CharacterContainer");
        if (container == null) return;

        var players = Traverse.Create(__instance).Field("_players").GetValue<IList>();
        var visualsList = container.GetChildren().OfType<NCreatureVisuals>().ToList();

        if (players != null && players.Count > 0 && visualsList.Count == players.Count)
        {
            // NFakeMerchant.AfterRoomIsLoaded inserts each player's visuals at index 0 via MoveChildSafely.
            for (int k = 0; k < players.Count; k++)
            {
                if (!string.Equals(RoomVisualHelper.ExtractCharacterId(players[k]), TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
                    continue;
                var targetVisuals = visualsList[visualsList.Count - 1 - k];
                SetOriginalVisualBodyAlpha(targetVisuals, 0f);

                var fakeNode = targetVisuals.GetNodeOrNull<Node2D>(FakeShopNodeName);
                if (fakeNode == null)
                {
                    fakeNode = TomJerryGlobals.AttachCombatActor(
                        targetVisuals, FakeShopNodeName, "jerry", TomJerryGlobals.JerryBaseScale, 0f, false, false);
                }
                if (fakeNode == null) continue;
                fakeNode.Position = Vector2.Zero;
                fakeNode.Call("play_clip_only", TomJerryGlobals.MerchantIdleClip, true);
            }
            return;
        }

        // Fallback if container layout differs from expected _players order
        var fallbackVisual = container.GetNodeOrNull<NCreatureVisuals>("Necrobinder")
            ?? visualsList.FirstOrDefault(v => v.Name.ToString().Contains("Necrobinder", StringComparison.OrdinalIgnoreCase));
        if (fallbackVisual == null) return;

        SetOriginalVisualBodyAlpha(fallbackVisual, 0f);
        var node = fallbackVisual.GetNodeOrNull<Node2D>(FakeShopNodeName)
            ?? TomJerryGlobals.AttachCombatActor(
                fallbackVisual, FakeShopNodeName, "jerry", TomJerryGlobals.JerryBaseScale, 0f, false, false);
        if (node == null) return;
        node.Position = Vector2.Zero;
        node.Call("play_clip_only", TomJerryGlobals.MerchantIdleClip, true);
    }
}

[HarmonyPatch(typeof(NFakeMerchant), "_ExitTree")]
internal static class NFakeMerchant_ExitTree_TomJerry_Patch
{
    private static void Prefix(NFakeMerchant __instance)
    {
        TomJerryGlobals.IsInShop = false;
        var container = __instance.GetNodeOrNull<Control>("%CharacterContainer");
        if (container == null) return;
        foreach (var visuals in container.GetChildren().OfType<NCreatureVisuals>())
        {
            visuals.GetNodeOrNull<Node>("TomJerryFakeShop")?.QueueFree();
        }
    }
}

[HarmonyPatch(typeof(NRestSiteRoom), nameof(NRestSiteRoom._Ready))]
internal static class NRestSiteRoom_Ready_TomJerry_Patch
{
    private static readonly string[][] JerrySnackGroups =
    {
        new[] { "jerry_drink_milk" },
        new[] { "jerry_eatcake" },
        new[] { "jerry_small_cheeseprepare+eatcheese" },
        new[] { "jerry_apple_skill" },
        new[]
        {
            "jerry_heyaoshui_caise", "jerry_heyaoshui_hongse", "jerry_heyaoshui_lanse",
            "jerry_heyaoshui_lvjinse", "jerry_heyaoshui_lvse", "jerry_heyaoshui_yinbaise"
        }
    };

    private static readonly string[][] TomSnackGroups =
    {
        new[] { "fencer_tom_drinkmilk_all" },
        new[] { "fencer_tom_eatcake" },
        new[]
        {
            "fencer_tom_heyaoshui_caise", "fencer_tom_heyaoshui_hongse", "fencer_tom_heyaoshui_lanse",
            "fencer_tom_heyaoshui_lvjinse", "fencer_tom_heyaoshui_lvse", "fencer_tom_heyaoshui_yinbaise"
        }
    };

    private static void Postfix(NRestSiteRoom __instance)
    {
        TomJerryGlobals.IsInShop = true;
        var runState = Traverse.Create(__instance).Field("_runState").GetValue();
        if (runState == null) return;

        var players = Traverse.Create(runState).Property("Players").GetValue<IList>()
            ?? Traverse.Create(runState).Field("Players").GetValue<IList>();
        if (players == null) return;

        for (int i = 0; i < players.Count; i++)
        {
            if (!string.Equals(RoomVisualHelper.ExtractCharacterId(players[i]), TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
                continue;

            var container = __instance.GetNodeOrNull<Control>($"BgContainer/Character_{i + 1}");
            if (container == null) continue;

            bool replaceOsty = SkinChangerCompat.ShouldReplaceOsty();
            float facing = (i % 2 == 1) ? -1f : 1f;

            string tomName = $"TomJerryCampTom_{i}";
            var tomNode = container.GetNodeOrNull<Node2D>(tomName);
            if (replaceOsty)
            {
                if (tomNode == null)
                {
                    tomNode = TomJerryGlobals.AttachCombatActor(
                        container, tomName, "tom", TomJerryGlobals.RestTomScale, 0f, false, false);
                }
                if (tomNode != null)
                {
                    tomNode.Position = i < 2
                        ? new Vector2(-200f * facing, 215f)
                        : new Vector2(185f * facing, 110f);
                    tomNode.Call("set_facing", facing);
                    tomNode.Call("start_rest_loop", "fencer_tom_idle", RoomVisualHelper.BuildSnackGroups(TomSnackGroups), 2.2f, 5.2f);
                }
            }
            else if (tomNode != null)
            {
                container.RemoveChild(tomNode);
                tomNode.QueueFree();
                tomNode = null;
            }

            string jerryName = $"TomJerryCampJerry_{i}";
            var jerryNode = container.GetNodeOrNull<Node2D>(jerryName);
            if (jerryNode == null)
            {
                jerryNode = TomJerryGlobals.AttachCombatActor(
                    container, jerryName, "jerry", TomJerryGlobals.RestJerryScale, 0f, false, false);
            }
            if (jerryNode != null)
            {
                jerryNode.Position = new Vector2(0f, 190f);
                jerryNode.Call("set_facing", facing);
                jerryNode.Call("start_rest_loop", "jerry_idle", RoomVisualHelper.BuildSnackGroups(JerrySnackGroups), 1.5f, 4.0f);
            }

            RoomVisualHelper.SetRestOriginalAlpha(
                container,
                0f,
                includeNecro: jerryNode != null,
                includeOsty: replaceOsty && tomNode != null);
        }
    }
}

[HarmonyPatch(typeof(NRestSiteRoom), "OnProceedButtonReleased")]
internal static class NRestSiteRoom_Exit_TomJerry_Patch
{
    private static void Prefix()
    {
        TomJerryGlobals.IsInShop = false;
    }
}

[HarmonyPatch(typeof(NRestSiteRoom), "_ExitTree")]
internal static class NRestSiteRoom_ExitTree_TomJerry_Patch
{
    private static void Prefix(NRestSiteRoom __instance)
    {
        TomJerryGlobals.IsInShop = false;
        var runState = Traverse.Create(__instance).Field("_runState").GetValue();
        if (runState == null) return;
        var players = Traverse.Create(runState).Property("Players").GetValue<IList>()
            ?? Traverse.Create(runState).Field("Players").GetValue<IList>();
        if (players == null) return;

        for (int i = 0; i < players.Count; i++)
        {
            var container = __instance.GetNodeOrNull<Control>($"BgContainer/Character_{i + 1}");
            if (container == null) continue;
            var existingTom = container.GetNodeOrNull<Node>($"TomJerryCampTom_{i}");
            var existingJerry = container.GetNodeOrNull<Node>($"TomJerryCampJerry_{i}");
            RoomVisualHelper.SetRestOriginalAlpha(
                container,
                1f,
                includeNecro: existingJerry != null,
                includeOsty: existingTom != null);
            existingTom?.QueueFree();
            existingJerry?.QueueFree();
        }
    }
}
