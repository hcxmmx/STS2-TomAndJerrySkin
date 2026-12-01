using System;
using System.Linq;
using System.Reflection;
using Godot;
using HarmonyLib;
using MegaCrit.Sts2.Core.Models;

namespace Hcxmmx.TomAndJerryMod.Scripts;

internal static class SkinChangerCompat
{
    public const string ModProviderId = "Hcxmmx_TomAndJerry_Skin";
    public const string PreviewActorNodeName = "TomAndJerryPreviewActor";
    public const string OstyPreviewActorNodeName = "TomAndJerryOstyPreviewActor";
    private const string PreviewSurfacePath = "VisualContainer/PreviewSprite";

    private static readonly object Sync = new();
    private static bool _previewPatched;
    private static bool _ostyPreviewPatched;
    private static Type? _skinServiceType;
    private static PropertyInfo? _configProperty;
    private static Func<string, string?>? _selectedRuntimeProvider;
    private static MethodInfo? _selectedRuntimeProviderMethod;

    public static void EnsurePreviewPatchApplied(Harmony? harmony = null)
    {
        try
        {
            lock (Sync)
            {
                if (_previewPatched && _ostyPreviewPatched)
                    return;

                var previewType = _previewPatched ? null : AccessTools.TypeByName("STS2SkinChanger.Core.FrameworkModelPreview");
                var ostyPanelType = _ostyPreviewPatched ? null : AccessTools.TypeByName("STS2SkinChanger.Ui.OstyModelPreviewPanel");
                if (previewType == null && ostyPanelType == null)
                    return;

                ResolveSkinServiceMembers();
                Harmony? lazyHarmony = harmony;

                if (previewType != null && !_previewPatched)
                {
                    var tryRefresh = AccessTools.Method(previewType, "TryRefresh", new[] { typeof(Node), typeof(CharacterModel) })
                        ?? AccessTools.Method(previewType, "TryRefresh");
                    if (tryRefresh != null)
                    {
                        if (Harmony.GetPatchInfo(tryRefresh)?.Postfixes.Any(p => p.owner == TomJerryGlobals.HarmonyId) == true)
                        {
                            _previewPatched = true;
                        }
                        else
                        {
                            lazyHarmony ??= new Harmony(TomJerryGlobals.HarmonyId);
                            lazyHarmony.Patch(
                                tryRefresh,
                                postfix: new HarmonyMethod(typeof(SkinChangerCompat), nameof(OnPreviewRefreshed)));
                            _previewPatched = true;
                        }
                    }
                }

                if (ostyPanelType != null && !_ostyPreviewPatched)
                {
                    var refreshModel = AccessTools.Method(ostyPanelType, "RefreshModel", Type.EmptyTypes)
                        ?? AccessTools.Method(ostyPanelType, "RefreshModel");
                    if (refreshModel != null)
                    {
                        if (Harmony.GetPatchInfo(refreshModel)?.Postfixes.Any(p => p.owner == TomJerryGlobals.HarmonyId) == true)
                        {
                            _ostyPreviewPatched = true;
                        }
                        else
                        {
                            lazyHarmony ??= new Harmony(TomJerryGlobals.HarmonyId);
                            lazyHarmony.Patch(
                                refreshModel,
                                postfix: new HarmonyMethod(typeof(SkinChangerCompat), nameof(OnOstyPreviewRefreshed)));
                            _ostyPreviewPatched = true;
                        }
                    }
                }
            }
        }
        catch (Exception ex)
        {
            GD.PushWarning($"[TomJerry] SkinChanger preview patch setup failed: {ex.Message}");
        }
    }

    private static void ResolveSkinServiceMembers()
    {
        _skinServiceType ??= AccessTools.TypeByName("STS2SkinChanger.Core.SkinService");
        if (_skinServiceType == null)
            return;

        _configProperty ??= AccessTools.Property(_skinServiceType, "Config");
        if (_selectedRuntimeProvider == null && _selectedRuntimeProviderMethod == null)
        {
            _selectedRuntimeProviderMethod =
                AccessTools.Method(_skinServiceType, "GetSelectedRuntimeProvider", new[] { typeof(string) })
                ?? AccessTools.Method(_skinServiceType, "GetSelectedRuntimeProvider");

            if (_selectedRuntimeProviderMethod != null)
            {
                try
                {
                    _selectedRuntimeProvider = _selectedRuntimeProviderMethod.CreateDelegate<Func<string, string?>>();
                }
                catch
                {
                    _selectedRuntimeProvider = null;
                }
            }
        }
    }

    public static bool IsTomJerrySelectedAsNecrobinderRuntimeProvider()
    {
        try
        {
            MethodInfo? fallbackMethod;
            Func<string, string?>? fastDelegate;
            lock (Sync)
            {
                ResolveSkinServiceMembers();
                fastDelegate = _selectedRuntimeProvider;
                fallbackMethod = _selectedRuntimeProviderMethod;
            }

            string? provider = fastDelegate != null
                ? fastDelegate("necrobinder")
                : fallbackMethod?.Invoke(null, new object[] { "necrobinder" }) as string;

            return MatchesModProviderId(provider);
        }
        catch
        {
            return false;
        }
    }

    internal static bool MatchesModProviderId(string? provider) =>
        !string.IsNullOrEmpty(provider) && (
            string.Equals(provider, ModProviderId, StringComparison.OrdinalIgnoreCase)
            || provider.StartsWith(ModProviderId + "::source:", StringComparison.OrdinalIgnoreCase));

    public static bool ShouldReplaceOsty()
    {
        Type? skinServiceType;
        PropertyInfo? configProp;
        lock (Sync)
        {
            ResolveSkinServiceMembers();
            skinServiceType = _skinServiceType;
            configProp = _configProperty;
        }

        return ShouldReplaceOstyFromService(skinServiceType, configProp);
    }

    internal static bool ShouldReplaceOstyFromService(Type? skinServiceType, PropertyInfo? configProp)
    {
        if (skinServiceType == null)
            return true;
        if (configProp == null)
            return false;

        object? config;
        try
        {
            config = configProp.GetValue(null);
        }
        catch
        {
            return false;
        }

        return config == null || ShouldReplaceOstyFromConfig(config);
    }

    internal static bool ShouldReplaceOstyFromConfig(object config)
    {
        try
        {
            var cfgType = config.GetType();
            var impostorProp = AccessTools.Property(cfgType, "CompanionImpostorSkinId");
            var variantProp = AccessTools.Property(cfgType, "CompanionProviderVariantId");
            var decoupledProp = AccessTools.Property(cfgType, "CompanionSelectionDecoupled");
            var getSelectionMethod = AccessTools.Method(cfgType, "GetSelection", new[] { typeof(string) });
            if (impostorProp == null || variantProp == null || decoupledProp == null || getSelectionMethod == null)
                return false;

            string? impostorSkinId = impostorProp.GetValue(config) as string;
            string? providerVariantId = variantProp.GetValue(config) as string;
            string? ostySelection = getSelectionMethod.Invoke(config, new object[] { "osty" }) as string;
            if (decoupledProp.GetValue(config) is not bool decoupled)
                return false;

            return string.IsNullOrEmpty(impostorSkinId)
                && string.IsNullOrEmpty(providerVariantId)
                && string.Equals(ostySelection, "__base__", StringComparison.OrdinalIgnoreCase)
                && !decoupled;
        }
        catch
        {
            return false;
        }
    }

    private static void OnPreviewRefreshed(Node? selector, CharacterModel? character, bool __result)
    {
        try
        {
            if (!__result)
                return;

            if (selector == null || !GodotObject.IsInstanceValid(selector))
                return;

            var entry = TomJerryGlobals.GetCharacterEntry(character);
            if (!string.Equals(entry, TomJerryGlobals.TargetCharacterId, StringComparison.OrdinalIgnoreCase))
                return;

            SyncOstyPreviewFromSelector(selector);

            if (!IsTomJerrySelectedAsNecrobinderRuntimeProvider())
                return;

            var surface = selector.GetNodeOrNull<Node2D>(PreviewSurfacePath);
            if (surface == null || !GodotObject.IsInstanceValid(surface))
                return;

            foreach (Node child in surface.GetChildren().ToArray())
            {
                if (string.Equals(child.Name.ToString(), PreviewActorNodeName, StringComparison.Ordinal))
                {
                    surface.RemoveChild(child);
                    child.QueueFree();
                }
            }

            TomJerryGlobals.EnsureWarmupStarted(selector);

            var previewRoot = new Node2D { Name = PreviewActorNodeName };
            surface.AddChild(previewRoot);

            var jerryNode = TomJerryGlobals.AttachCombatActor(
                previewRoot,
                "JerryPreview",
                "jerry",
                1.0f,
                0f,
                dampParentScale: false,
                audioEnabled: false);
            if (jerryNode == null)
            {
                surface.RemoveChild(previewRoot);
                previewRoot.QueueFree();
                return;
            }

            try
            {
                AccessTools.Method(surface.GetType(), "StopCapture")?.Invoke(surface, null);
            }
            catch
            {
            }

            if (surface.GetNodeOrNull<CanvasItem>("ModelImage") is { } modelImage && GodotObject.IsInstanceValid(modelImage))
                modelImage.Modulate = Colors.Transparent;

            jerryNode.Call("play_clip_only", "jerry_idle", true);
            BindPreviewLayoutSync(previewRoot, jerryNode, selector, surface, isTom: false);
        }
        catch (Exception ex)
        {
            GD.PushWarning($"[TomJerry] SkinChanger preview refresh failed: {ex.Message}");
        }
    }

    private static void SyncOstyPreviewFromSelector(Node selector)
    {
        var ostyPanel = selector.GetParent()?.GetNodeOrNull<Control>("STS2OstyModelPreview");
        if (ostyPanel == null || !GodotObject.IsInstanceValid(ostyPanel))
            return;

        if (ostyPanel.IsVisibleInTree())
        {
            SyncOstyPreviewPanel(ostyPanel);
            return;
        }

        Callable.From(() =>
        {
            if (GodotObject.IsInstanceValid(ostyPanel) && !ostyPanel.IsQueuedForDeletion() && ostyPanel.IsVisibleInTree())
                SyncOstyPreviewPanel(ostyPanel);
        }).CallDeferred();
    }

    private static void OnOstyPreviewRefreshed(Control? __instance) => SyncOstyPreviewPanel(__instance);

    private static void SyncOstyPreviewPanel(Control? ostyPanel)
    {
        try
        {
            if (ostyPanel == null || !GodotObject.IsInstanceValid(ostyPanel) || !ostyPanel.IsVisibleInTree())
                return;

            var container = ostyPanel.GetNodeOrNull<Node2D>("VisualContainer");
            if (container == null || !GodotObject.IsInstanceValid(container))
                return;

            bool shouldShowTom = IsTomJerrySelectedAsNecrobinderRuntimeProvider() && ShouldReplaceOsty();
            if (!shouldShowTom)
            {
                RemoveNamedChildren(container, OstyPreviewActorNodeName);
                SetVanillaOstyPreviewHidden(container, hidden: false);
                return;
            }

            var existingRoot = container.GetNodeOrNull<Node2D>(OstyPreviewActorNodeName);
            if (existingRoot != null && GodotObject.IsInstanceValid(existingRoot) && !existingRoot.IsQueuedForDeletion())
            {
                var existingTom = existingRoot.GetNodeOrNull<Node2D>("TomPreview");
                if (existingTom != null && GodotObject.IsInstanceValid(existingTom))
                {
                    SetVanillaOstyPreviewHidden(container, hidden: true);
                    MarkOstyLoadedKey(ostyPanel);
                    FitPreviewNode(existingRoot, existingTom, ostyPanel, container, isTom: true);
                    return;
                }
                RemoveNamedChildren(container, OstyPreviewActorNodeName);
            }

            TomJerryGlobals.EnsureWarmupStarted(ostyPanel);

            var previewRoot = new Node2D { Name = OstyPreviewActorNodeName };
            container.AddChild(previewRoot);

            var tomNode = TomJerryGlobals.AttachCombatActor(
                previewRoot,
                "TomPreview",
                "tom",
                1.0f,
                0f,
                dampParentScale: false,
                audioEnabled: false);
            if (tomNode == null)
            {
                container.RemoveChild(previewRoot);
                previewRoot.QueueFree();
                SetVanillaOstyPreviewHidden(container, hidden: false);
                return;
            }

            SetVanillaOstyPreviewHidden(container, hidden: true);
            MarkOstyLoadedKey(ostyPanel);
            tomNode.Call("play_clip_only", "fencer_tom_idle", true);
            BindPreviewLayoutSync(previewRoot, tomNode, ostyPanel, container, isTom: true);
        }
        catch (Exception ex)
        {
            GD.PushWarning($"[TomJerry] SkinChanger osty preview refresh failed: {ex.Message}");
        }
    }

    private static void MarkOstyLoadedKey(Control ostyPanel)
    {
        try
        {
            AccessTools.Field(ostyPanel.GetType(), "_loadedKey")?.SetValue(ostyPanel, "__tom_and_jerry_preview__");
        }
        catch
        {
        }
    }

    private static void RemoveNamedChildren(Node parent, string nodeName)
    {
        foreach (Node child in parent.GetChildren().ToArray())
        {
            if (string.Equals(child.Name.ToString(), nodeName, StringComparison.Ordinal))
            {
                parent.RemoveChild(child);
                child.QueueFree();
            }
        }
    }

    private static void SetVanillaOstyPreviewHidden(Node2D container, bool hidden)
    {
        foreach (string childName in new[] { "OstyPreviewSpine", "OstyPreviewScene" })
        {
            var node = container.GetNodeOrNull<CanvasItem>(childName);
            if (node == null || !GodotObject.IsInstanceValid(node))
                continue;

            node.Modulate = hidden ? Colors.Transparent : Colors.White;
            try
            {
                if (node.HasMethod("set_time_scale"))
                    node.Call("set_time_scale", hidden ? 0.0 : 1.0);
            }
            catch
            {
            }
        }
    }

    private static void BindPreviewLayoutSync(Node2D previewRoot, Node2D actorNode, Node selector, Node2D spaceNode, bool isTom)
    {
        var frame = selector.GetNodeOrNull<Control>("NinePatchRect") ?? selector as Control;
        FitPreviewNode(previewRoot, actorNode, selector, spaceNode, isTom);

        Action refit = () =>
        {
            if (!GodotObject.IsInstanceValid(previewRoot) || previewRoot.IsQueuedForDeletion())
                return;
            if (!GodotObject.IsInstanceValid(actorNode) || !GodotObject.IsInstanceValid(selector) || !GodotObject.IsInstanceValid(spaceNode))
                return;
            FitPreviewNode(previewRoot, actorNode, selector, spaceNode, isTom);
        };

        Callable.From(refit).CallDeferred();

        if (frame != null && GodotObject.IsInstanceValid(frame))
        {
            frame.ItemRectChanged += refit;
            previewRoot.TreeExiting += () =>
            {
                if (GodotObject.IsInstanceValid(frame))
                    frame.ItemRectChanged -= refit;
            };
        }
    }

    private static void FitPreviewNode(Node2D previewRoot, Node2D actorNode, Node selector, Node2D? container2D, bool isTom = false)
    {
        Rect2 area = ComputePreviewArea(selector, container2D);
        Rect2 bounds = ReadActorBounds(actorNode, isTom);

        float fitScale = Mathf.Clamp(
            Mathf.Min(area.Size.X / bounds.Size.X, area.Size.Y / bounds.Size.Y) * 0.86f,
            0.15f,
            3.0f);

        previewRoot.Scale = new Vector2(fitScale, fitScale);
        previewRoot.Position = new Vector2(
            area.GetCenter().X - bounds.GetCenter().X * fitScale,
            area.GetCenter().Y - bounds.GetCenter().Y * fitScale);
    }

    private static Rect2 ComputePreviewArea(Node selector, Node2D? container2D)
    {
        var fallback = new Rect2(20f, 20f, 160f, 220f);
        var frame = selector.GetNodeOrNull<Control>("NinePatchRect") ?? selector as Control;
        if (frame == null || !GodotObject.IsInstanceValid(frame))
            return fallback;

        Rect2 panel;
        if (container2D != null && GodotObject.IsInstanceValid(container2D) && container2D.IsInsideTree() && frame.IsInsideTree())
        {
            Transform2D containerTf = container2D.GlobalTransform;
            if (containerTf.IsFinite() && !Mathf.IsZeroApprox(containerTf.Determinant()))
            {
                panel = containerTf.AffineInverse() * frame.GetGlobalTransform() * new Rect2(Vector2.Zero, frame.Size);
            }
            else
            {
                panel = new Rect2(frame.Position, frame.Size);
            }
        }
        else
        {
            panel = new Rect2(frame.Position, frame.Size);
        }

        Rect2 area = panel.Grow(-12f);

        var footer = selector.GetNodeOrNull<Control>("HBoxContainer");
        if (footer != null && GodotObject.IsInstanceValid(footer) && footer.Visible && footer.IsInsideTree()
            && container2D != null && GodotObject.IsInstanceValid(container2D) && container2D.IsInsideTree())
        {
            Transform2D containerTf = container2D.GlobalTransform;
            if (containerTf.IsFinite() && !Mathf.IsZeroApprox(containerTf.Determinant()))
            {
                Rect2 footerRect = containerTf.AffineInverse() * footer.GetGlobalTransform() * new Rect2(Vector2.Zero, footer.Size);
                if (footerRect.Position.Y > area.Position.Y && footerRect.Position.Y < panel.End.Y)
                {
                    float maxBottom = Mathf.Min(area.End.Y, footerRect.Position.Y - 12f);
                    area.Size = new Vector2(area.Size.X, maxBottom - area.Position.Y);
                }
            }
        }

        if (!area.Size.IsFinite() || area.Size.X <= 4f || area.Size.Y <= 4f)
            return fallback;

        return area;
    }

    private static Rect2 ReadActorBounds(Node2D actorNode, bool isTom)
    {
        var fallback = isTom
            ? new Rect2(-120f, -260f, 240f, 265f)
            : new Rect2(-85f, -195f, 170f, 200f);
        try
        {
            var actorObj = actorNode.Get("actor").AsGodotObject();
            if (actorObj != null && GodotObject.IsInstanceValid(actorObj))
            {
                Rect2 bounds = actorObj.Get("bounds").AsRect2();
                if (bounds.Position.IsFinite() && bounds.Size.IsFinite() && bounds.Size.X > 1f && bounds.Size.Y > 1f)
                    return bounds;
            }
        }
        catch
        {
        }
        return fallback;
    }
}
