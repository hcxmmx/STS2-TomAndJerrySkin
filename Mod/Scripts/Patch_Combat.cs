using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using Godot;
using HarmonyLib;
using MegaCrit.Sts2.Core.Combat;
using MegaCrit.Sts2.Core.Commands;
using MegaCrit.Sts2.Core.Entities.Creatures;
using MegaCrit.Sts2.Core.Helpers;
using MegaCrit.Sts2.Core.Models;
using MegaCrit.Sts2.Core.Nodes.Combat;
using MegaCrit.Sts2.Core.Nodes.Vfx;

namespace Hcxmmx.TomAndJerryMod.Scripts;

internal static class CombatRegistry
{
    public static readonly Dictionary<Creature, NCreature> Creatures = new();
    public static string CurrentCombatIntroId { get; private set; } = TomJerryGlobals.IntroIds[0];
    private static double _combatStartSeconds = -10.0;

    public static void Cleanup()
    {
        foreach (var kv in Creatures.ToList())
        {
            if (!GodotObject.IsInstanceValid(kv.Value))
                Creatures.Remove(kv.Key);
        }
    }

    public static string PickIntroForPlayer()
    {
        CurrentCombatIntroId = TomJerryGlobals.IntroIds[TomJerryGlobals.Rng.Next(TomJerryGlobals.IntroIds.Length)];
        _combatStartSeconds = Time.GetTicksMsec() / 1000.0;
        return CurrentCombatIntroId;
    }

    public static bool IsWithinCombatIntroWindow()
    {
        double now = Time.GetTicksMsec() / 1000.0;
        return now - _combatStartSeconds <= 2.5;
    }

    public static Node2D? FindActorRoot(Creature? creature)
    {
        if (creature == null) return null;
        if (!Creatures.TryGetValue(creature, out var nCreature) || !GodotObject.IsInstanceValid(nCreature))
            return null;
        return FindActorRoot(nCreature);
    }

    public static Node2D? FindActorRoot(NCreature? nCreature)
    {
        if (nCreature == null || !GodotObject.IsInstanceValid(nCreature)) return null;
        var visuals = nCreature.Visuals;
        if (visuals == null) return null;

        if (TomJerryGlobals.IsTargetNecrobinder(nCreature.Entity))
            return visuals.GetNodeOrNull<Node2D>(TomJerryGlobals.JerryRootName);
        if (TomJerryGlobals.IsOsty(nCreature.Entity))
            return visuals.GetNodeOrNull<Node2D>(TomJerryGlobals.TomRootName);
        return null;
    }

    public static bool HasActiveSkinInCombat()
    {
        if (TomJerryGlobals.IsInShop) return false;
        Cleanup();
        foreach (var kv in Creatures)
        {
            var root = FindActorRoot(kv.Value);
            if (root != null && GodotObject.IsInstanceValid(root) && root.IsVisibleInTree())
                return true;
        }
        return false;
    }
}

internal static class LowHealthBinder
{
    private static readonly MethodInfo? LowHealthGetter =
        AccessTools.PropertyGetter(typeof(CharacterModel), "IsLowHealth");

    public static void Bind(Creature creature, Node2D jerryRoot)
    {
        var character = creature.Player?.Character;
        Func<Creature, bool>? officialCheck = character != null
            ? LowHealthGetter?.Invoke(character, null) as Func<Creature, bool>
            : null;

        void Refresh(int _, int __)
        {
            if (!GodotObject.IsInstanceValid(jerryRoot) || jerryRoot.IsQueuedForDeletion())
                return;
            bool low = officialCheck != null
                ? officialCheck(creature)
                : creature.MaxHp > 0 && creature.CurrentHp <= creature.MaxHp * 0.35m;
            jerryRoot.Call("set_low_health", low);
        }

        creature.CurrentHpChanged += Refresh;
        creature.MaxHpChanged += Refresh;
        jerryRoot.TreeExiting += () =>
        {
            creature.CurrentHpChanged -= Refresh;
            creature.MaxHpChanged -= Refresh;
        };
        Refresh(0, 0);
    }
}

[HarmonyPatch(typeof(NCreature), nameof(NCreature._Ready))]
internal static class NCreature_Ready_TomJerry_Patch
{
    private static void Postfix(NCreature __instance)
    {
        if (__instance?.Entity == null) return;
        CombatRegistry.Cleanup();
        var entity = __instance.Entity;
        CombatRegistry.Creatures[entity] = __instance;

        var visuals = __instance.Visuals;
        if (visuals == null) return;

        bool isJerry = TomJerryGlobals.IsTargetNecrobinder(entity);
        bool isTom = TomJerryGlobals.IsOsty(entity);
        if (!isJerry && !isTom) return;

        string rootName = isJerry ? TomJerryGlobals.JerryRootName : TomJerryGlobals.TomRootName;
        if (visuals.HasNode(rootName)) return;

        var originalBody = visuals.GetNodeOrNull<Node2D>("%Visuals");
        if (originalBody != null)
        {
            // Keep Spine running invisibly so STS2 Form VFX and facing sign updates still work.
            originalBody.Show();
            var transparent = originalBody.Modulate;
            transparent.A = 0.0f;
            originalBody.Modulate = transparent;
        }

        bool audioEnabled = !NonInteractiveMode.IsActive;
        var root = TomJerryGlobals.AttachCombatActor(
            visuals,
            rootName,
            isJerry ? "jerry" : "tom",
            isJerry ? TomJerryGlobals.JerryBaseScale : TomJerryGlobals.TomBaseScale,
            isJerry ? 0f : TomJerryGlobals.TomGroundOffsetY,
            dampParentScale: isTom,
            audioEnabled: audioEnabled);

        if (root == null) return;

        root.Call("set_global_speed", TomJerryGlobals.CurrentPlaybackSpeed);
        root.Call("set_sfx_volume", TomJerryGlobals.CurrentSfxLinearVolume);
        if (isJerry)
        {
            LowHealthBinder.Bind(entity, root);
            string introId = CombatRegistry.PickIntroForPlayer();
            root.Call("play_intro", introId);
        }
        else if (CombatRegistry.IsWithinCombatIntroWindow())
        {
            root.Call("play_intro", CombatRegistry.CurrentCombatIntroId);
        }

        var syncTimer = new Godot.Timer
        {
            Name = "TomJerrySyncTimer",
            WaitTime = 0.05,
            Autostart = true
        };
        root.AddChild(syncTimer);
        syncTimer.Timeout += () =>
        {
            if (!GodotObject.IsInstanceValid(root) || root.IsQueuedForDeletion())
            {
                syncTimer.Stop();
                syncTimer.QueueFree();
                return;
            }
            if (GodotObject.IsInstanceValid(originalBody))
            {
                float sign = Mathf.Sign(originalBody!.Scale.X);
                if (sign != 0f)
                    root.Call("set_facing", sign);
            }
            root.Call("set_global_speed", TomJerryGlobals.CurrentPlaybackSpeed);
            root.Call("set_sfx_volume", TomJerryGlobals.CurrentSfxLinearVolume);
        };
    }
}

[HarmonyPatch(typeof(NCreature), nameof(NCreature.SetAnimationTrigger))]
internal static class NCreature_SetAnimationTrigger_TomJerry_Patch
{
    private static void Postfix(NCreature __instance, string trigger)
    {
        if (TomJerryGlobals.IsInShop) return;
        var root = CombatRegistry.FindActorRoot(__instance);
        if (root == null) return;
        root.Call("set_global_speed", TomJerryGlobals.CurrentPlaybackSpeed);
        root.Call("set_sfx_volume", TomJerryGlobals.CurrentSfxLinearVolume);
        root.Call("handle_trigger", trigger ?? "");
    }
}

[HarmonyPatch(typeof(NDamageBlockedVfx), nameof(NDamageBlockedVfx.Create))]
internal static class NDamageBlockedVfx_Create_TomJerry_Patch
{
    private static void Postfix(Creature target)
    {
        if (TomJerryGlobals.IsInShop || target == null || target.IsDead) return;
        var root = CombatRegistry.FindActorRoot(target);
        if (root == null || !root.IsVisibleInTree()) return;
        root.Call("set_global_speed", TomJerryGlobals.CurrentPlaybackSpeed);
        root.Call("trigger_block");
    }
}

[HarmonyPatch(typeof(NCreature), "AnimDie")]
internal static class NCreature_AnimDie_TomJerry_Patch
{
    private static void Prefix(NCreature __instance)
    {
        var root = CombatRegistry.FindActorRoot(__instance);
        root?.Call("handle_trigger", "Dead");
    }
}

[HarmonyPatch(typeof(NCreature), nameof(NCreature.StartReviveAnim))]
internal static class NCreature_StartReviveAnim_TomJerry_Patch
{
    private static void Postfix(NCreature __instance)
    {
        var root = CombatRegistry.FindActorRoot(__instance);
        root?.Call("handle_trigger", "Revive");
    }
}

[HarmonyPatch]
internal static class CombatManager_EndCombatInternal_TomJerry_Patch
{
    private static MethodBase TargetMethod()
    {
        var methods = typeof(CombatManager)
            .GetMethods(BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic)
            .Where(m => m.Name == "EndCombatInternal")
            .ToArray();
        return methods.SingleOrDefault(m => m.GetParameters().Length == 1)
            ?? methods.Single(m => m.GetParameters().Length == 0);
    }

    private static void Prefix()
    {
        CombatRegistry.Cleanup();
        foreach (var entry in CombatRegistry.Creatures.ToList())
        {
            var root = CombatRegistry.FindActorRoot(entry.Value);
            if (root == null || !GodotObject.IsInstanceValid(root)) continue;
            root.Call("mark_combat_ended", true);
        }
        CombatRegistry.Creatures.Clear();
    }
}

[HarmonyPatch(typeof(SfxCmd), nameof(SfxCmd.Play), new[] { typeof(string), typeof(float) })]
internal static class SfxCmd_Play_SuppressOriginal_TomJerry_Patch
{
    private static bool Prefix(string sfx)
    {
        if (string.IsNullOrEmpty(sfx))
            return true;
        if (string.Equals(sfx, "event:/sfx/characters/necrobinder/necrobinder_select", StringComparison.OrdinalIgnoreCase))
            return false;
        if (!CombatRegistry.HasActiveSkinInCombat())
            return true;
        if (sfx.StartsWith("event:/sfx/characters/necrobinder/", StringComparison.OrdinalIgnoreCase) ||
            sfx.StartsWith("event:/sfx/characters/osty/", StringComparison.OrdinalIgnoreCase))
            return false;
        return true;
    }
}
