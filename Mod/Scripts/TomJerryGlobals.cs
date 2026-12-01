using System;
using Godot;
using HarmonyLib;
using MegaCrit.Sts2.Core.Entities.Creatures;
using MegaCrit.Sts2.Core.Localization;
using MegaCrit.Sts2.Core.Models.Monsters;
using MegaCrit.Sts2.Core.Saves;
using MegaCrit.Sts2.Core.Settings;

namespace Hcxmmx.TomAndJerryMod.Scripts;

internal static class TomJerryGlobals
{
    public const string TargetCharacterId = "NECROBINDER";
    public const string HarmonyId = "sts2.hcxmmx.tomandjerry.visuals";

    public const string CombatActorScriptPath = "res://Hcxmmx_TomAndJerry_Skin/Shared/CombatActor.gd";
    public const string JerryRootName = "TomJerry_JerryRoot";
    public const string TomRootName = "TomJerry_TomRoot";

    public const float JerryBaseScale = 1.05f;
    public const float TomBaseScale = 0.88f;
    public const float TomGroundOffsetY = 0f;

    // RestSite Character_1..4 containers carry 0.5x scale; 1.35 aligns Tom (~252px screen height) with vanilla rest characters, 1.60 keeps combat 1.05:0.88 ratio.
    public const float RestJerryScale = 1.60f;
    public const float RestTomScale = 1.35f;
    public const string MerchantIdleClip = "jerry_idle_bf";

    public const string SelectStageScriptPath = "res://Hcxmmx_TomAndJerry_Skin/Shared/SelectStage.gd";
    public const string WarmupScriptPath = "res://Hcxmmx_TomAndJerry_Skin/Shared/TomJerryWarmup.gd";
    public const string AvatarIconPath = "res://Hcxmmx_TomAndJerry_Skin/Shared/UI/avatar_icon.png";
    public const string AvatarOutlinePath = "res://Hcxmmx_TomAndJerry_Skin/Shared/UI/avatar_outline.png";

    private static string CurrentLanguageCode
    {
        get
        {
            try
            {
                var locLang = LocManager.Instance?.Language;
                if (!string.IsNullOrWhiteSpace(locLang)) return locLang;
            }
            catch { }

            try
            {
                var savedLang = SaveManager.Instance?.SettingsSave?.Language;
                if (!string.IsNullOrWhiteSpace(savedLang)) return savedLang;
            }
            catch { }

            return TranslationServer.GetLocale() ?? "eng";
        }
    }

    public static string CharacterDisplayName
    {
        get
        {
            var lang = CurrentLanguageCode;
            if (lang.StartsWith("zht", StringComparison.OrdinalIgnoreCase) ||
                lang.Contains("tw", StringComparison.OrdinalIgnoreCase) ||
                lang.Contains("hk", StringComparison.OrdinalIgnoreCase))
                return "湯姆與傑瑞";
            if (lang.StartsWith("zh", StringComparison.OrdinalIgnoreCase))
                return "汤姆与杰瑞";
            return "Tom & Jerry";
        }
    }

    public static string CharacterDescription
    {
        get
        {
            var lang = CurrentLanguageCode;
            if (lang.StartsWith("zht", StringComparison.OrdinalIgnoreCase) ||
                lang.Contains("tw", StringComparison.OrdinalIgnoreCase) ||
                lang.Contains("hk", StringComparison.OrdinalIgnoreCase))
                return "追逐半生的老冤家意外墜入高塔，只好先聯手清場再分勝負。\n起司、利劍與災厄，全在這場華麗的鬧劇裡。";
            if (lang.StartsWith("zh", StringComparison.OrdinalIgnoreCase))
                return "追逐半生的老冤家意外坠入高塔，只好先联手清场再分胜负。\n奶酪、利剑与灾厄，全在这场华丽的闹剧里。";
            return "Lifelong rivals tumble into the Spire together—calling a truce just long enough to clear the room.\nCheese, rapiers, and doom collide in one grand slapstick duel.";
        }
    }

    public static readonly string[] IntroIds =
    {
        "intro_run",
        "intro_dash_salute",
        "intro_drop_apple"
    };

    public static readonly Random Rng = new();
    public static bool IsInShop { get; set; }

    private static GDScript? _cachedCombatActorScript;
    private static GDScript? _cachedSelectStageScript;
    private static GDScript? _cachedWarmupScript;
    private static bool _warmupStarted;
    private static Texture2D? _cachedAvatarIconTexture;
    private static Texture2D? _cachedAvatarOutlineTexture;

    public static Texture2D? AvatarIconTexture => _cachedAvatarIconTexture ??= LoadPckPngTexture(AvatarIconPath);
    public static Texture2D? AvatarOutlineTexture => _cachedAvatarOutlineTexture ??= LoadPckPngTexture(AvatarOutlinePath);

    public static void EnsureWarmupStarted(Node? hostNode)
    {
        if (_warmupStarted || hostNode == null || !GodotObject.IsInstanceValid(hostNode))
            return;
        var root = hostNode.GetTree()?.Root;
        if (root == null || !GodotObject.IsInstanceValid(root))
            return;
        if (root.HasNode("TomJerryWarmupNode"))
        {
            _warmupStarted = true;
            return;
        }
        if (_cachedWarmupScript == null && ResourceLoader.Exists(WarmupScriptPath))
            _cachedWarmupScript = ResourceLoader.Load<GDScript>(WarmupScriptPath);
        if (_cachedWarmupScript == null)
            return;
        var node = _cachedWarmupScript.New().AsGodotObject() as Node;
        if (node == null)
        {
            node = new Node();
            node.SetScript(_cachedWarmupScript);
        }
        node.Name = "TomJerryWarmupNode";
        _warmupStarted = true;
        root.CallDeferred(Node.MethodName.AddChild, node);
    }

    public static GDScript? LoadSelectStageScript()
    {
        if (_cachedSelectStageScript == null && ResourceLoader.Exists(SelectStageScriptPath))
            _cachedSelectStageScript = ResourceLoader.Load<GDScript>(SelectStageScriptPath);
        return _cachedSelectStageScript;
    }

    private static Texture2D? LoadPckPngTexture(string resPath)
    {
        var bytes = Godot.FileAccess.GetFileAsBytes(resPath);
        if (bytes == null || bytes.Length == 0)
        {
            GD.PushWarning($"[TomJerry] Missing UI PNG in PCK: {resPath}");
            return null;
        }

        var img = new Image();
        var err = img.LoadPngFromBuffer(bytes);
        if (err != Error.Ok)
        {
            GD.PushWarning($"[TomJerry] Failed to decode UI PNG ({err}): {resPath}");
            return null;
        }

        return ImageTexture.CreateFromImage(img);
    }

    public static GDScript? LoadCombatActorScript()
    {
        if (_cachedCombatActorScript == null && ResourceLoader.Exists(CombatActorScriptPath))
            _cachedCombatActorScript = ResourceLoader.Load<GDScript>(CombatActorScriptPath);
        return _cachedCombatActorScript;
    }

    public static Node2D? AttachCombatActor(Node parent, string nodeName, string role,
        float baseScale, float groundOffsetY, bool dampParentScale, bool audioEnabled)
    {
        var script = LoadCombatActorScript();
        if (script == null)
        {
            GD.PushWarning($"[TomJerry] Missing CombatActor script: {CombatActorScriptPath}");
            return null;
        }

        var node = script.New().AsGodotObject() as Node2D;
        if (node == null)
        {
            node = new Node2D();
            node.SetScript(script);
        }

        node.Name = nodeName;
        parent.AddChild(node);
        node.Call("setup_role", role, baseScale, groundOffsetY, dampParentScale, audioEnabled);
        return node;
    }

    public static float CurrentPlaybackSpeed
    {
        get
        {
            try
            {
                var fastMode = SaveManager.Instance?.PrefsSave?.FastMode;
                return fastMode switch
                {
                    FastModeType.Fast => 1.0f,
                    FastModeType.Instant => 1.3f,
                    _ => 1.0f
                };
            }
            catch
            {
                return 1.0f;
            }
        }
    }

    public static float CurrentSfxLinearVolume
    {
        get
        {
            try
            {
                var settings = SaveManager.Instance?.SettingsSave;
                if (settings == null) return 1.0f;
                return Mathf.Clamp(settings.VolumeMaster * settings.VolumeSfx, 0.0f, 1.0f);
            }
            catch
            {
                return 1.0f;
            }
        }
    }

    public static bool IsTargetNecrobinder(Creature? creature)
    {
        var charId = creature?.Player?.Character?.Id?.Entry;
        return charId != null && string.Equals(charId, TargetCharacterId, StringComparison.OrdinalIgnoreCase);
    }

    public static bool IsOsty(Creature? creature) => creature?.Monster is Osty;

    public static string? GetCharacterEntry(object? model)
    {
        if (model == null) return null;
        var modelTraverse = Traverse.Create(model);
        var idObj = modelTraverse.Property("Id").GetValue() ?? modelTraverse.Field("Id").GetValue();
        if (idObj == null) return null;

        var idTraverse = Traverse.Create(idObj);
        return idTraverse.Property("Entry").GetValue<string>()
            ?? idTraverse.Field("Entry").GetValue<string>();
    }
}
