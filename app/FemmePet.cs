using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using WinForms = System.Windows.Forms;

namespace FemmePet
{
    public enum PetState
    {
        Idle,
        Working,
        Background,
        NeedsInput,
        Ready,
        Blocked,
        Sleeping
    }

    public enum SpriteStyleMode
    {
        Mixed,
        Official,
        Chibi,
        Animated,
        Fanart
    }

    public sealed class AnimationClip
    {
        public string Id { get; set; }
        public string Style { get; set; }
        public string RenderMode { get; set; }
        public HashSet<string> Moods { get; set; }
        public HashSet<string> Emotions { get; set; }
        public List<BitmapSource> Frames { get; set; }
        public List<int> FrameDelaysMs { get; set; }
        public double TargetHeight { get; set; }

        public AnimationClip()
        {
            Id = string.Empty;
            Style = "official";
            RenderMode = "smooth";
            Moods = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            Emotions = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            Frames = new List<BitmapSource>();
            FrameDelaysMs = new List<int>();
            TargetHeight = 135.0;
        }
    }

    public sealed class PetConfig
    {
        public const double MinScale = 0.4;
        public const double MaxScale = 2.5;

        public bool Enabled { get; set; }
        public double Scale { get; set; }
        public double Left { get; set; }
        public double Top { get; set; }
        public bool Topmost { get; set; }
        public bool AutoWalk { get; set; }
        public bool HideOnFullscreen { get; set; }
        public string BubbleMode { get; set; }
        public string StyleMode { get; set; }

        public PetConfig()
        {
            Enabled = true;
            Scale = 1.0;
            Left = -1;
            Top = -1;
            Topmost = true;
            AutoWalk = true;
            HideOnFullscreen = true;
            BubbleMode = "always";
            StyleMode = "mixed";
        }

        public void Normalize()
        {
            if (double.IsNaN(Scale) || double.IsInfinity(Scale))
            {
                Scale = 1.0;
            }
            if (Scale < MinScale)
            {
                Scale = MinScale;
            }
            if (Scale > MaxScale)
            {
                Scale = MaxScale;
            }

            if (double.IsNaN(Left) || double.IsInfinity(Left))
            {
                Left = -1;
            }
            if (double.IsNaN(Top) || double.IsInfinity(Top))
            {
                Top = -1;
            }

            if (!string.Equals(BubbleMode, "always", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(BubbleMode, "working", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(BubbleMode, "off", StringComparison.OrdinalIgnoreCase))
            {
                BubbleMode = "always";
            }
            else
            {
                BubbleMode = BubbleMode.ToLowerInvariant();
            }

            StyleMode = NormalizeStyle(StyleMode);
        }

        public static string NormalizeStyle(string raw)
        {
            if (string.Equals(raw, "official", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(raw, "full", StringComparison.OrdinalIgnoreCase))
            {
                return "official";
            }
            if (string.Equals(raw, "chibi", StringComparison.OrdinalIgnoreCase))
            {
                return "chibi";
            }
            if (string.Equals(raw, "animated", StringComparison.OrdinalIgnoreCase))
            {
                return "animated";
            }
            if (string.Equals(raw, "fanart", StringComparison.OrdinalIgnoreCase))
            {
                return "fanart";
            }
            return "mixed";
        }

        public static string GetConfigPath()
        {
            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return System.IO.Path.Combine(System.IO.Path.Combine(localAppData, "FemmePet"), "config.json");
        }

        public static PetConfig Load()
        {
            string path = GetConfigPath();
            try
            {
                if (File.Exists(path))
                {
                    string json = File.ReadAllText(path, Encoding.UTF8);
                    JavaScriptSerializer serializer = new JavaScriptSerializer();
                    PetConfig loaded = serializer.Deserialize<PetConfig>(json);
                    if (loaded != null)
                    {
                        loaded.Normalize();
                        return loaded;
                    }
                }
            }
            catch
            {
                // Fall back to defaults if config is corrupted or unreadable.
            }

            PetConfig fallback = new PetConfig();
            fallback.Normalize();
            return fallback;
        }

        public void Save()
        {
            Normalize();
            string path = GetConfigPath();
            string dir = System.IO.Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
            {
                Directory.CreateDirectory(dir);
            }

            JavaScriptSerializer serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(this);
            string tmpPath = path + ".tmp." + Process.GetCurrentProcess().Id.ToString();

            File.WriteAllText(tmpPath, json, new UTF8Encoding(false));
            if (File.Exists(path))
            {
                try
                {
                    File.Replace(tmpPath, path, null);
                    return;
                }
                catch
                {
                    File.Delete(path);
                }
            }
            File.Move(tmpPath, path);
        }
    }

    internal static class NativeMethods
    {
        public const int GWL_EXSTYLE = -20;
        public const int WS_EX_TOOLWINDOW = 0x00000080;
        public const int WS_EX_APPWINDOW = 0x00040000;

        public const int WM_HOTKEY = 0x0312;
        public const uint MOD_ALT = 0x0001;
        public const uint MOD_WIN = 0x0008;
        public const uint VK_F = 0x46;

        public const uint MONITOR_DEFAULTTONEAREST = 0x00000002;

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT
        {
            public int X;
            public int Y;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        public struct MONITORINFO
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
        }

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool DestroyIcon(IntPtr hIcon);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetCursorPos(out POINT lpPoint);

        [DllImport("shell32.dll")]
        public static extern int SHQueryUserNotificationState(out uint pquns);

        [DllImport("user32.dll", EntryPoint = "GetWindowLong", SetLastError = true)]
        private static extern int GetWindowLong32(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr", SetLastError = true)]
        private static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "SetWindowLong", SetLastError = true)]
        private static extern int SetWindowLong32(IntPtr hWnd, int nIndex, int dwNewLong);

        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtr", SetLastError = true)]
        private static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

        public static IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex)
        {
            if (IntPtr.Size == 8)
            {
                return GetWindowLongPtr64(hWnd, nIndex);
            }
            return new IntPtr(GetWindowLong32(hWnd, nIndex));
        }

        public static IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong)
        {
            if (IntPtr.Size == 8)
            {
                return SetWindowLongPtr64(hWnd, nIndex, dwNewLong);
            }
            return new IntPtr(SetWindowLong32(hWnd, nIndex, dwNewLong.ToInt32()));
        }
    }

    internal static class BridgeFiles
    {
        public const int DefaultPort = 47841;
        public const string AuthHeader = "x-femme-pet-token";
        public const string ScheduledTaskName = "FemmePetLauncher";

        public static string GetBridgeDir()
        {
            string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return System.IO.Path.Combine(profile, ".femme-pet");
        }

        public static string GetBridgePath()
        {
            return System.IO.Path.Combine(GetBridgeDir(), "http-bridge.json");
        }

        public static string GenerateHexToken(int byteCount)
        {
            byte[] bytes = new byte[byteCount];
            using (RNGCryptoServiceProvider rng = new RNGCryptoServiceProvider())
            {
                rng.GetBytes(bytes);
            }
            StringBuilder sb = new StringBuilder(byteCount * 2);
            for (int i = 0; i < bytes.Length; i++)
            {
                sb.Append(bytes[i].ToString("x2"));
            }
            return sb.ToString();
        }

        public static void WriteBridgeInfo(string token, int port, int pid)
        {
            string dir = GetBridgeDir();
            if (!Directory.Exists(dir))
            {
                Directory.CreateDirectory(dir);
            }

            Dictionary<string, object> payload = new Dictionary<string, object>();
            payload["token"] = token;
            payload["port"] = port;
            payload["pid"] = pid;

            JavaScriptSerializer serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(payload);
            string path = GetBridgePath();
            string tmpPath = path + ".tmp." + pid.ToString();

            File.WriteAllText(tmpPath, json, new UTF8Encoding(false));
            if (File.Exists(path))
            {
                try
                {
                    File.Replace(tmpPath, path, null);
                    return;
                }
                catch
                {
                    File.Delete(path);
                }
            }
            File.Move(tmpPath, path);
        }

        public static void DeleteBridgeInfoIfOwned(int pid)
        {
            try
            {
                string path = GetBridgePath();
                if (!File.Exists(path))
                {
                    return;
                }
                string json = File.ReadAllText(path, Encoding.UTF8);
                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> map = serializer.Deserialize<Dictionary<string, object>>(json);
                if (map != null && map.ContainsKey("pid"))
                {
                    int filePid = Convert.ToInt32(map["pid"]);
                    if (filePid == pid)
                    {
                        File.Delete(path);
                    }
                }
            }
            catch
            {
                // Ignore cleanup failures during exit.
            }
        }

        public static void TryNotifyExistingInstanceShow()
        {
            try
            {
                string path = GetBridgePath();
                if (!File.Exists(path))
                {
                    return;
                }

                string json = File.ReadAllText(path, Encoding.UTF8);
                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> map = serializer.Deserialize<Dictionary<string, object>>(json);
                if (map == null || !map.ContainsKey("token"))
                {
                    return;
                }

                string token = Convert.ToString(map["token"]);
                int port = DefaultPort;
                if (map.ContainsKey("port"))
                {
                    int parsedPort;
                    if (int.TryParse(Convert.ToString(map["port"]), out parsedPort) && parsedPort > 0 && parsedPort <= 65535)
                    {
                        port = parsedPort;
                    }
                }

                if (string.IsNullOrEmpty(token))
                {
                    return;
                }

                string body = "{\"action\":\"show\"}";
                byte[] bodyBytes = Encoding.UTF8.GetBytes(body);
                StringBuilder req = new StringBuilder();
                req.Append("POST /control HTTP/1.1\r\n");
                req.Append("Host: 127.0.0.1:" + port.ToString() + "\r\n");
                req.Append("Content-Type: application/json\r\n");
                req.Append(AuthHeader + ": " + token + "\r\n");
                req.Append("Content-Length: " + bodyBytes.Length.ToString() + "\r\n");
                req.Append("Connection: close\r\n\r\n");

                byte[] headerBytes = Encoding.ASCII.GetBytes(req.ToString());
                using (TcpClient client = new TcpClient())
                {
                    IAsyncResult ar = client.BeginConnect(IPAddress.Loopback, port, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(1200))
                    {
                        return;
                    }
                    client.EndConnect(ar);
                    client.SendTimeout = 1200;
                    client.ReceiveTimeout = 1200;
                    using (NetworkStream stream = client.GetStream())
                    {
                        stream.Write(headerBytes, 0, headerBytes.Length);
                        stream.Write(bodyBytes, 0, bodyBytes.Length);
                        stream.Flush();
                    }
                }
            }
            catch
            {
                // Ignore if the existing instance is shutting down or unreachable.
            }
        }
    }

    public sealed class FemmeWindow : Window
    {
        private const int HotkeyId = 0x4650;
        private const double BaseSpriteHeight = 135.0;
        private const double DefaultChibiHeight = 90.0;
        private const double ClipRotateSeconds = 10.0;
        private const int DefaultFrameDelayMs = 150;
        private const int MinFrameDelayMs = 20;
        private const int MaxFrameDelayMs = 60000;
        private const int PropertyTagFrameDelay = 0x5100;
        private const double IdleToSleepSeconds = 90.0;
        private const double ReadyDurationSeconds = 12.0;

        private static readonly string[] GreetQuips = new string[]
        {
            "Cheers! Femme is here!",
            "Pouring a glass for you.",
            "Your goddess is on duty."
        };

        private static readonly string[] IdleQuips = new string[]
        {
            "Sipping slow, standing by.",
            "Glass full, mind sharp.",
            "Lounge mode, darling.",
            "Just vibing by the bar."
        };

        private static readonly string[] PatQuips = new string[]
        {
            "Hehe, watch the drink!",
            "Headpats? Yes please!",
            "Careful, I'm a bit tipsy.",
            "Cheers to good taste!",
            "Divine service, right?"
        };

        private static readonly string[] WakeQuips = new string[]
        {
            "Mmm... back on duty!",
            "Awake! Refill time?",
            "Yawn... missed me?"
        };

        private static readonly string[] ReadyQuips = new string[]
        {
            "Cheers! Clean pour!",
            "Raise a glass, passed!",
            "Smooth finish, darling."
        };

        private static readonly string[] BlockedQuips = new string[]
        {
            "Hic! Hit a little snag.",
            "Oops, spilled the glass!",
            "Sour pour! Check logs."
        };

        private static readonly HashSet<string> ExemptShellClasses = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Progman",
            "WorkerW",
            "Shell_TrayWnd",
            "Shell_SecondaryTrayWnd"
        };

        private readonly object _sync = new object();
        private readonly PetConfig _config;
        private readonly string _token;
        private readonly int _pid;
        private readonly Random _rng = new Random();

        private PetState _state = PetState.Idle;
        private string _emotion = "curious";
        private string _statusLabel = "Cheers! Femme is here!";
        private string _conversationId = string.Empty;
        private int _completedTasks = 0;
        private int _toolCalls = 0;

        private DateTime _stateChangedUtc = DateTime.UtcNow;
        private DateTime _lastActivityUtc = DateTime.UtcNow;
        private DateTime _lastTickUtc = DateTime.UtcNow;
        private DateTime _lastQuipUtc = DateTime.UtcNow;
        private DateTime _lastPatUtc = DateTime.MinValue;
        private int _patStreak = 0;
        private DateTime _readyUntilUtc = DateTime.MinValue;
        private DateTime _jumpUntilUtc = DateTime.MinValue;
        private DateTime _nextWalkUtc = DateTime.UtcNow.AddSeconds(10);
        private DateTime _walkUntilUtc = DateTime.MinValue;
        private DateTime _nextFullscreenCheckUtc = DateTime.MinValue;

        private bool _loadedOnce = false;
        private bool _bridgeStarted = false;
        private double _walkDirection = 1.0;
        private bool _hiddenByFullscreen = false;
        private bool _isDragging = false;
        private bool _dragMoved = false;
        private NativeMethods.POINT _dragStartCursor;
        private double _dragStartLeft;
        private double _dragStartTop;

        private IntPtr _hwnd = IntPtr.Zero;
        private HwndSource _hwndSource;
        private bool _hotkeyRegistered = false;
        private bool _shuttingDown = false;

        private HttpListener _httpListener;
        private Thread _httpThread;

        private DispatcherTimer _animTimer;

        // UI Elements
        private StackPanel _rootPanel;
        private Border _bubbleBorder;
        private TextBlock _bubbleStar;
        private TextBlock _bubbleText;
        private Grid _spriteStage;
        private Image _spriteImage;
        private Grid _fallbackSprite;
        private Border _badgeContainer;
        private TextBlock _badgeText;
        private TextBlock _sleepText;
        private TextBlock _sparkleLeft;
        private TextBlock _sparkleRight;

        // Transforms
        private ScaleTransform _spriteScale;
        private TranslateTransform _spriteTranslate;
        private RotateTransform _spriteRotate;
        private TranslateTransform _badgeTranslate;
        private TranslateTransform _sleepTranslate;

        // Context Menu Items
        private MenuItem _menuStatusHeader;
        private MenuItem _menuAutoWalk;
        private MenuItem _menuTopmost;
        private MenuItem _menuHideFullscreen;
        private Dictionary<double, MenuItem> _scaleMenuItems = new Dictionary<double, MenuItem>();
        private Dictionary<string, MenuItem> _bubbleMenuItems = new Dictionary<string, MenuItem>(StringComparer.OrdinalIgnoreCase);
        private Dictionary<string, MenuItem> _styleMenuItems = new Dictionary<string, MenuItem>(StringComparer.OrdinalIgnoreCase);

        private static readonly KeyValuePair<string, string>[] StyleMenuOptions = new KeyValuePair<string, string>[]
        {
            new KeyValuePair<string, string>("mixed", "Style: GIF-First Mixed"),
            new KeyValuePair<string, string>("official", "Style: Official & Game"),
            new KeyValuePair<string, string>("chibi", "Style: Chibi & Cute"),
            new KeyValuePair<string, string>("animated", "Style: Animated GIFs Only"),
            new KeyValuePair<string, string>("fanart", "Style: Illustrations & Cutouts")
        };

        // System Tray Icon & Menu
        private WinForms.NotifyIcon _trayIcon;
        private WinForms.ContextMenuStrip _trayMenu;
        private System.Drawing.Icon _trayIconHandle;
        private WinForms.ToolStripMenuItem _trayStatusHeader;
        private WinForms.ToolStripMenuItem _trayToggleVisible;
        private WinForms.ToolStripMenuItem _trayAutoWalk;
        private WinForms.ToolStripMenuItem _trayTopmost;
        private WinForms.ToolStripMenuItem _trayHideFullscreen;
        private Dictionary<double, WinForms.ToolStripMenuItem> _trayScaleItems = new Dictionary<double, WinForms.ToolStripMenuItem>();
        private Dictionary<string, WinForms.ToolStripMenuItem> _trayBubbleItems = new Dictionary<string, WinForms.ToolStripMenuItem>(StringComparer.OrdinalIgnoreCase);
        private Dictionary<string, WinForms.ToolStripMenuItem> _trayStyleItems = new Dictionary<string, WinForms.ToolStripMenuItem>(StringComparer.OrdinalIgnoreCase);

        private readonly List<AnimationClip> _clips = new List<AnimationClip>();
        private AnimationClip _activeClip;
        private string _activeMoodKey = "idle";
        private string _activeEmotionKey = "curious";
        private SpriteStyleMode _activeStyleMode = SpriteStyleMode.Mixed;
        private int _activeFrameIndex = 0;
        private double _frameElapsedMs = 0.0;
        private DateTime _nextClipRotateUtc = DateTime.UtcNow.AddSeconds(ClipRotateSeconds);
        private double _lastAppliedSpriteHeight = 0.0;
        private string _activeClipIdSnapshot = string.Empty;
        private string _activeClipStyleSnapshot = string.Empty;
        private string _activeClipRenderModeSnapshot = "smooth";

        private double _spriteAspectRatio = 1.0;

        public FemmeWindow(PetConfig config)
        {
            _config = config;
            lock (_sync)
            {
                _config.Enabled = true;
                _statusLabel = PickRandomQuip(GreetQuips, string.Empty);
                _lastQuipUtc = DateTime.UtcNow;
                try
                {
                    _config.Save();
                }
                catch
                {
                    // Best effort persist on startup.
                }
            }
            _pid = Process.GetCurrentProcess().Id;
            _token = BridgeFiles.GenerateHexToken(16);

            Title = "Femme Soule - Antigravity Pet";
            AllowsTransparency = true;
            WindowStyle = WindowStyle.None;
            Background = Brushes.Transparent;
            ShowInTaskbar = false;
            Topmost = _config.Topmost;
            ResizeMode = ResizeMode.NoResize;
            SizeToContent = SizeToContent.WidthAndHeight;

            BuildVisualTree();
            BuildContextMenu();
            ApplyScaleAndBubble();

            SourceInitialized += OnSourceInitialized;
            Loaded += OnLoaded;
            Closing += OnClosing;
            if (Application.Current != null)
            {
                Application.Current.SessionEnding += delegate
                {
                    Cleanup();
                };
            }
        }

        private string PickRandomQuip(string[] pool, string avoidText)
        {
            if (pool == null || pool.Length == 0)
            {
                return string.Empty;
            }
            if (pool.Length == 1)
            {
                return pool[0];
            }

            List<string> candidates = new List<string>(pool.Length);
            for (int i = 0; i < pool.Length; i++)
            {
                if (!string.Equals(pool[i], avoidText, StringComparison.Ordinal))
                {
                    candidates.Add(pool[i]);
                }
            }
            if (candidates.Count == 0)
            {
                return pool[_rng.Next(pool.Length)];
            }
            return candidates[_rng.Next(candidates.Count)];
        }

        private void BuildVisualTree()
        {
            _rootPanel = new StackPanel();
            _rootPanel.Orientation = Orientation.Vertical;
            _rootPanel.HorizontalAlignment = HorizontalAlignment.Center;
            _rootPanel.Margin = new Thickness(14, 10, 14, 10);

            // Drunken Goddess Reflux status pill bubble
            _bubbleBorder = new Border();
            _bubbleBorder.Background = new SolidColorBrush(Color.FromArgb(236, 24, 16, 28));
            _bubbleBorder.BorderBrush = new SolidColorBrush(Color.FromRgb(0xF4, 0x72, 0xB6));
            _bubbleBorder.BorderThickness = new Thickness(1.3);
            _bubbleBorder.CornerRadius = new CornerRadius(12);
            _bubbleBorder.Padding = new Thickness(10, 4, 10, 4);
            _bubbleBorder.Margin = new Thickness(0, 0, 0, 6);
            _bubbleBorder.MaxWidth = 224;
            _bubbleBorder.HorizontalAlignment = HorizontalAlignment.Center;
            _bubbleBorder.Cursor = Cursors.Hand;

            StackPanel bubbleRow = new StackPanel();
            bubbleRow.Orientation = Orientation.Horizontal;
            bubbleRow.VerticalAlignment = VerticalAlignment.Center;

            _bubbleStar = new TextBlock();
            _bubbleStar.Text = "\u2726";
            _bubbleStar.Foreground = new SolidColorBrush(Color.FromRgb(0xFB, 0x71, 0x85));
            _bubbleStar.FontSize = 11.5;
            _bubbleStar.FontWeight = FontWeights.Bold;
            _bubbleStar.Margin = new Thickness(0, 0, 6, 0);
            _bubbleStar.VerticalAlignment = VerticalAlignment.Center;

            _bubbleText = new TextBlock();
            _bubbleText.Text = _statusLabel;
            _bubbleText.Foreground = new SolidColorBrush(Color.FromRgb(0xFD, 0xF2, 0xF8));
            _bubbleText.FontFamily = new FontFamily("Segoe UI");
            _bubbleText.FontSize = 11.5;
            _bubbleText.FontWeight = FontWeights.SemiBold;
            _bubbleText.TextTrimming = TextTrimming.CharacterEllipsis;
            _bubbleText.TextWrapping = TextWrapping.NoWrap;
            _bubbleText.MaxWidth = 186;
            _bubbleText.VerticalAlignment = VerticalAlignment.Center;

            bubbleRow.Children.Add(_bubbleStar);
            bubbleRow.Children.Add(_bubbleText);
            _bubbleBorder.Child = bubbleRow;
            _bubbleBorder.MouseLeftButtonDown += OnDragStart;
            _bubbleBorder.MouseMove += OnDragMove;
            _bubbleBorder.MouseLeftButtonUp += OnDragEnd;

            // Sprite stage
            _spriteStage = new Grid();
            _spriteStage.HorizontalAlignment = HorizontalAlignment.Center;
            _spriteStage.VerticalAlignment = VerticalAlignment.Bottom;
            _spriteStage.Margin = new Thickness(8, 12, 8, 4);
            _spriteStage.ClipToBounds = false;

            _spriteScale = new ScaleTransform(1.0, 1.0);
            _spriteTranslate = new TranslateTransform(0.0, 0.0);
            _spriteRotate = new RotateTransform(0.0);

            TransformGroup tg = new TransformGroup();
            tg.Children.Add(_spriteScale);
            tg.Children.Add(_spriteRotate);
            tg.Children.Add(_spriteTranslate);

            LoadAnimations();
            _activeStyleMode = ParseStyleMode(_config.StyleMode);
            _activeMoodKey = "idle";
            _activeEmotionKey = _emotion;
            _activeClip = SelectClipForMood(_activeMoodKey, _activeEmotionKey, _activeStyleMode, null, false);
            _activeFrameIndex = 0;
            _frameElapsedMs = 0.0;
            _nextClipRotateUtc = DateTime.UtcNow.AddSeconds(ClipRotateSeconds);
            UpdateActiveClipSnapshot();

            if (_activeClip != null && _activeClip.Frames.Count > 0)
            {
                BitmapSource initialFrame = _activeClip.Frames[0];
                if (initialFrame.PixelHeight > 0)
                {
                    _spriteAspectRatio = (double)initialFrame.PixelWidth / (double)initialFrame.PixelHeight;
                }
                _spriteImage = new Image();
                _spriteImage.Source = initialFrame;
                _spriteImage.Stretch = Stretch.Uniform;
                _spriteImage.Width = double.NaN;
                _spriteImage.HorizontalAlignment = HorizontalAlignment.Center;
                _spriteImage.VerticalAlignment = VerticalAlignment.Bottom;
                _spriteImage.RenderTransformOrigin = new Point(0.5, 0.75);
                _spriteImage.RenderTransform = tg;
                _spriteImage.Cursor = Cursors.Hand;
                ApplySpriteScalingMode(_activeClip);
                _spriteImage.MouseLeftButtonDown += OnDragStart;
                _spriteImage.MouseMove += OnDragMove;
                _spriteImage.MouseLeftButtonUp += OnDragEnd;
                _spriteStage.Children.Add(_spriteImage);
            }
            else
            {
                _spriteAspectRatio = 0.85;
                _fallbackSprite = BuildFallbackSprite(tg);
                _fallbackSprite.MouseLeftButtonDown += OnDragStart;
                _fallbackSprite.MouseMove += OnDragMove;
                _fallbackSprite.MouseLeftButtonUp += OnDragEnd;
                _spriteStage.Children.Add(_fallbackSprite);
            }

            // Sparkle accents
            _sparkleLeft = new TextBlock();
            _sparkleLeft.Text = "\u2726";
            _sparkleLeft.Foreground = new SolidColorBrush(Color.FromRgb(0xF4, 0x72, 0xB6));
            _sparkleLeft.FontSize = 14;
            _sparkleLeft.FontWeight = FontWeights.Bold;
            _sparkleLeft.HorizontalAlignment = HorizontalAlignment.Left;
            _sparkleLeft.VerticalAlignment = VerticalAlignment.Top;
            _sparkleLeft.Margin = new Thickness(-4, 6, 0, 0);
            _sparkleLeft.IsHitTestVisible = false;
            _sparkleLeft.Opacity = 0.0;

            _sparkleRight = new TextBlock();
            _sparkleRight.Text = "\u2665";
            _sparkleRight.Foreground = new SolidColorBrush(Color.FromRgb(0xFB, 0x71, 0x85));
            _sparkleRight.FontSize = 14;
            _sparkleRight.FontWeight = FontWeights.Bold;
            _sparkleRight.HorizontalAlignment = HorizontalAlignment.Right;
            _sparkleRight.VerticalAlignment = VerticalAlignment.Top;
            _sparkleRight.Margin = new Thickness(0, 2, -4, 0);
            _sparkleRight.IsHitTestVisible = false;
            _sparkleRight.Opacity = 0.0;

            // Floating state badge
            _badgeTranslate = new TranslateTransform(0, 0);
            _badgeContainer = new Border();
            _badgeContainer.CornerRadius = new CornerRadius(10);
            _badgeContainer.Padding = new Thickness(6, 2, 6, 2);
            _badgeContainer.HorizontalAlignment = HorizontalAlignment.Right;
            _badgeContainer.VerticalAlignment = VerticalAlignment.Top;
            _badgeContainer.Margin = new Thickness(0, -8, -6, 0);
            _badgeContainer.Background = new SolidColorBrush(Color.FromArgb(236, 24, 16, 28));
            _badgeContainer.BorderBrush = new SolidColorBrush(Color.FromRgb(0xF4, 0x72, 0xB6));
            _badgeContainer.BorderThickness = new Thickness(1.2);
            _badgeContainer.RenderTransform = _badgeTranslate;
            _badgeContainer.IsHitTestVisible = false;
            _badgeContainer.Visibility = Visibility.Collapsed;

            _badgeText = new TextBlock();
            _badgeText.FontFamily = new FontFamily("Segoe UI Symbol");
            _badgeText.FontSize = 13;
            _badgeText.FontWeight = FontWeights.Bold;
            _badgeText.Foreground = new SolidColorBrush(Color.FromRgb(0xFB, 0x71, 0x85));
            _badgeContainer.Child = _badgeText;

            // Sleeping Zzz text
            _sleepTranslate = new TranslateTransform(0, 0);
            _sleepText = new TextBlock();
            _sleepText.Text = "Zzz";
            _sleepText.FontFamily = new FontFamily("Segoe UI");
            _sleepText.FontSize = 14;
            _sleepText.FontWeight = FontWeights.Bold;
            _sleepText.Foreground = new SolidColorBrush(Color.FromRgb(0xF9, 0xA8, 0xD4));
            _sleepText.HorizontalAlignment = HorizontalAlignment.Right;
            _sleepText.VerticalAlignment = VerticalAlignment.Top;
            _sleepText.Margin = new Thickness(0, -4, 2, 0);
            _sleepText.RenderTransform = _sleepTranslate;
            _sleepText.IsHitTestVisible = false;
            _sleepText.Visibility = Visibility.Collapsed;

            _spriteStage.Children.Add(_sparkleLeft);
            _spriteStage.Children.Add(_sparkleRight);
            _spriteStage.Children.Add(_badgeContainer);
            _spriteStage.Children.Add(_sleepText);

            _rootPanel.Children.Add(_bubbleBorder);
            _rootPanel.Children.Add(_spriteStage);

            Content = _rootPanel;
        }

        private void ApplySpriteScalingMode(AnimationClip clip)
        {
            if (_spriteImage == null)
            {
                return;
            }
            bool usePixel = clip != null && string.Equals(clip.RenderMode, "pixel", StringComparison.OrdinalIgnoreCase);
            BitmapScalingMode desired = usePixel ? BitmapScalingMode.NearestNeighbor : BitmapScalingMode.HighQuality;
            if (RenderOptions.GetBitmapScalingMode(_spriteImage) != desired)
            {
                RenderOptions.SetBitmapScalingMode(_spriteImage, desired);
            }
        }

        private Grid BuildFallbackSprite(TransformGroup tg)
        {
            Grid g = new Grid();
            g.RenderTransformOrigin = new Point(0.5, 0.75);
            g.RenderTransform = tg;
            g.Cursor = Cursors.Hand;

            Border card = new Border();
            card.CornerRadius = new CornerRadius(18);
            card.Background = new SolidColorBrush(Color.FromRgb(0x2A, 0x12, 0x26));
            card.BorderBrush = new SolidColorBrush(Color.FromRgb(0xF4, 0x72, 0xB6));
            card.BorderThickness = new Thickness(2);

            TextBlock emblem = new TextBlock();
            emblem.Text = "\u2726";
            emblem.FontSize = 44;
            emblem.Foreground = new SolidColorBrush(Color.FromRgb(0xFB, 0x71, 0x85));
            emblem.HorizontalAlignment = HorizontalAlignment.Center;
            emblem.VerticalAlignment = VerticalAlignment.Center;

            card.Child = emblem;
            g.Children.Add(card);
            return g;
        }

        private void LoadAnimations()
        {
            _clips.Clear();
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string[] manifestCandidates = new string[]
            {
                System.IO.Path.GetFullPath(System.IO.Path.Combine(baseDir, "assets", "animations", "manifest.json")),
                System.IO.Path.GetFullPath(System.IO.Path.Combine(baseDir, "..", "assets", "animations", "manifest.json"))
            };

            for (int i = 0; i < manifestCandidates.Length; i++)
            {
                string manifestPath = manifestCandidates[i];
                if (!File.Exists(manifestPath))
                {
                    continue;
                }

                try
                {
                    string json = File.ReadAllText(manifestPath, Encoding.UTF8);
                    List<AnimationClip> parsed = ParseManifestClips(json, System.IO.Path.GetDirectoryName(manifestPath));
                    if (parsed.Count > 0)
                    {
                        _clips.AddRange(parsed);
                        return;
                    }
                }
                catch
                {
                    // Fall back to next candidate or default sprite.
                }
            }

            BitmapImage fallbackBmp = LoadSpriteBitmap();
            if (fallbackBmp != null)
            {
                AnimationClip fallbackClip = new AnimationClip();
                fallbackClip.Id = "default_sprite";
                fallbackClip.Style = "official";
                fallbackClip.RenderMode = "smooth";
                fallbackClip.Moods = new HashSet<string>(
                    new string[] { "idle", "walk", "working", "background", "needs_input", "ready", "blocked", "sleeping" },
                    StringComparer.OrdinalIgnoreCase);
                fallbackClip.Frames.Add(fallbackBmp);
                fallbackClip.FrameDelaysMs.Add(1000);
                fallbackClip.TargetHeight = BaseSpriteHeight;
                _clips.Add(fallbackClip);
            }
        }

        private static List<AnimationClip> ParseManifestClips(string json, string manifestDir)
        {
            List<AnimationClip> result = new List<AnimationClip>();
            if (string.IsNullOrWhiteSpace(json) || string.IsNullOrEmpty(manifestDir))
            {
                return result;
            }

            JavaScriptSerializer serializer = new JavaScriptSerializer();
            Dictionary<string, object> root = serializer.Deserialize<Dictionary<string, object>>(json);
            if (root == null || !root.ContainsKey("clips"))
            {
                return result;
            }

            System.Collections.IEnumerable rawClips = root["clips"] as System.Collections.IEnumerable;
            if (rawClips == null)
            {
                return result;
            }

            int idx = 0;
            foreach (object item in rawClips)
            {
                idx++;
                Dictionary<string, object> entry = item as Dictionary<string, object>;
                if (entry == null)
                {
                    continue;
                }

                string id = GetString(entry, "id");
                if (string.IsNullOrEmpty(id))
                {
                    id = "clip_" + idx.ToString(System.Globalization.CultureInfo.InvariantCulture);
                }

                string styleRaw = GetString(entry, "style").ToLowerInvariant();
                string style = string.IsNullOrEmpty(styleRaw) ? "official" : styleRaw;

                string renderModeRaw = GetString(entry, "renderMode");
                if (string.IsNullOrEmpty(renderModeRaw))
                {
                    renderModeRaw = GetString(entry, "render_mode");
                }
                string renderMode = string.Equals(renderModeRaw, "pixel", StringComparison.OrdinalIgnoreCase)
                    ? "pixel"
                    : "smooth";

                HashSet<string> moods = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                object moodsObj;
                if (entry.TryGetValue("moods", out moodsObj))
                {
                    System.Collections.IEnumerable rawMoods = moodsObj as System.Collections.IEnumerable;
                    if (rawMoods != null && !(moodsObj is string))
                    {
                        foreach (object m in rawMoods)
                        {
                            string ms = m != null ? Convert.ToString(m).Trim().ToLowerInvariant() : string.Empty;
                            if (!string.IsNullOrEmpty(ms))
                            {
                                moods.Add(ms);
                            }
                        }
                    }
                }
                if (moods.Count == 0)
                {
                    moods.Add("idle");
                }

                HashSet<string> emotions = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                object emotionsObj;
                if (entry.TryGetValue("emotions", out emotionsObj))
                {
                    System.Collections.IEnumerable rawEmotions = emotionsObj as System.Collections.IEnumerable;
                    if (rawEmotions != null && !(emotionsObj is string))
                    {
                        foreach (object em in rawEmotions)
                        {
                            string es = em != null ? Convert.ToString(em).Trim().ToLowerInvariant() : string.Empty;
                            if (!string.IsNullOrEmpty(es))
                            {
                                emotions.Add(es);
                            }
                        }
                    }
                }

                string clipType = GetString(entry, "type").ToLowerInvariant();
                int frameMs = GetInt(entry, "frameMs");
                if (frameMs <= 0)
                {
                    frameMs = DefaultFrameDelayMs;
                }

                double targetHeight = GetDouble(entry, "targetHeight");
                if (targetHeight <= 0)
                {
                    targetHeight = string.Equals(style, "chibi", StringComparison.OrdinalIgnoreCase)
                        ? DefaultChibiHeight
                        : BaseSpriteHeight;
                }

                List<string> filePaths = new List<string>();
                object filesObj;
                if (entry.TryGetValue("files", out filesObj))
                {
                    System.Collections.IEnumerable rawFiles = filesObj as System.Collections.IEnumerable;
                    if (rawFiles != null && !(filesObj is string))
                    {
                        foreach (object f in rawFiles)
                        {
                            string rel = f != null ? Convert.ToString(f).Trim() : string.Empty;
                            if (!string.IsNullOrEmpty(rel))
                            {
                                filePaths.Add(System.IO.Path.GetFullPath(System.IO.Path.Combine(manifestDir, rel)));
                            }
                        }
                    }
                }
                if (filePaths.Count == 0)
                {
                    continue;
                }

                AnimationClip clip = new AnimationClip();
                clip.Id = id;
                clip.Style = style;
                clip.RenderMode = renderMode;
                clip.Moods = moods;
                clip.Emotions = emotions;
                clip.TargetHeight = targetHeight;

                bool isGif = string.Equals(clipType, "gif", StringComparison.OrdinalIgnoreCase) ||
                             (string.IsNullOrEmpty(clipType) && filePaths[0].EndsWith(".gif", StringComparison.OrdinalIgnoreCase));
                bool pixelArt = string.Equals(renderMode, "pixel", StringComparison.OrdinalIgnoreCase);

                if (isGif)
                {
                    for (int f = 0; f < filePaths.Count; f++)
                    {
                        LoadGifFrames(filePaths[f], frameMs, pixelArt, clip.Frames, clip.FrameDelaysMs);
                    }
                }
                else
                {
                    for (int f = 0; f < filePaths.Count; f++)
                    {
                        BitmapSource pngFrame = LoadPngFrame(filePaths[f]);
                        if (pngFrame != null)
                        {
                            clip.Frames.Add(pngFrame);
                            clip.FrameDelaysMs.Add(frameMs);
                        }
                    }
                }

                if (clip.Frames.Count > 0)
                {
                    result.Add(clip);
                }
            }

            return result;
        }

        private static int ResolveGifFrameDelayMs(byte[] delayBytes, int frameIndex, int safeFallbackMs)
        {
            int delayMs = safeFallbackMs;
            if (delayBytes != null && frameIndex >= 0 && delayBytes.Length >= (frameIndex + 1) * 4)
            {
                int rawCentisec = BitConverter.ToInt32(delayBytes, frameIndex * 4);
                if (rawCentisec > 0)
                {
                    long rawMs = (long)rawCentisec * 10L;
                    delayMs = rawMs >= MinFrameDelayMs
                        ? (int)Math.Min(rawMs, (long)MaxFrameDelayMs)
                        : MinFrameDelayMs;
                }
            }
            if (delayMs < MinFrameDelayMs)
            {
                delayMs = MinFrameDelayMs;
            }
            return delayMs;
        }

        private static void LoadGifFrames(
            string gifPath,
            int fallbackFrameMs,
            bool pixelArt,
            List<BitmapSource> outFrames,
            List<int> outDelaysMs)
        {
            if (string.IsNullOrEmpty(gifPath) || !File.Exists(gifPath))
            {
                return;
            }

            int safeFallbackMs = fallbackFrameMs > 0
                ? Math.Max(MinFrameDelayMs, Math.Min(fallbackFrameMs, MaxFrameDelayMs))
                : DefaultFrameDelayMs;

            try
            {
                using (System.Drawing.Image img = System.Drawing.Image.FromFile(gifPath))
                {
                    System.Drawing.Imaging.FrameDimension dim = System.Drawing.Imaging.FrameDimension.Time;
                    int frameCount = img.GetFrameCount(dim);
                    if (frameCount <= 0 || img.Width <= 0 || img.Height <= 0)
                    {
                        return;
                    }

                    byte[] delayBytes = null;
                    try
                    {
                        System.Drawing.Imaging.PropertyItem delayProp = img.GetPropertyItem(PropertyTagFrameDelay);
                        if (delayProp != null)
                        {
                            delayBytes = delayProp.Value;
                        }
                    }
                    catch
                    {
                        delayBytes = null;
                    }

                    // Reuse one GDI+ surface and MemoryStream across frames to avoid per-frame handle and buffer churn.
                    using (System.Drawing.Bitmap bmp = new System.Drawing.Bitmap(img.Width, img.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
                    using (System.Drawing.Graphics g = System.Drawing.Graphics.FromImage(bmp))
                    using (MemoryStream ms = new MemoryStream())
                    {
                        g.InterpolationMode = pixelArt
                            ? System.Drawing.Drawing2D.InterpolationMode.NearestNeighbor
                            : System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                        g.PixelOffsetMode = pixelArt
                            ? System.Drawing.Drawing2D.PixelOffsetMode.Half
                            : System.Drawing.Drawing2D.PixelOffsetMode.HighQuality;
                        g.SmoothingMode = pixelArt
                            ? System.Drawing.Drawing2D.SmoothingMode.None
                            : System.Drawing.Drawing2D.SmoothingMode.HighQuality;

                        System.Drawing.Rectangle destRect = new System.Drawing.Rectangle(0, 0, img.Width, img.Height);

                        for (int i = 0; i < frameCount; i++)
                        {
                            img.SelectActiveFrame(dim, i);
                            g.Clear(System.Drawing.Color.Transparent);
                            g.DrawImage(
                                img,
                                destRect,
                                0,
                                0,
                                img.Width,
                                img.Height,
                                System.Drawing.GraphicsUnit.Pixel);

                            int delayMs = ResolveGifFrameDelayMs(delayBytes, i, safeFallbackMs);

                            ms.SetLength(0);
                            ms.Position = 0;
                            bmp.Save(ms, System.Drawing.Imaging.ImageFormat.Png);
                            ms.Position = 0;
                            BitmapFrame frame = BitmapFrame.Create(
                                ms,
                                BitmapCreateOptions.PreservePixelFormat,
                                BitmapCacheOption.OnLoad);
                            if (frame.CanFreeze)
                            {
                                frame.Freeze();
                            }

                            outFrames.Add(frame);
                            outDelaysMs.Add(delayMs);
                        }
                    }
                }
            }
            catch
            {
                // Skip unreadable or malformed GIF files.
            }
        }

        private static BitmapSource LoadPngFrame(string filePath)
        {
            if (string.IsNullOrEmpty(filePath) || !File.Exists(filePath))
            {
                return null;
            }

            try
            {
                BitmapImage bmp = new BitmapImage();
                bmp.BeginInit();
                bmp.CacheOption = BitmapCacheOption.OnLoad;
                bmp.UriSource = new Uri(filePath, UriKind.Absolute);
                bmp.EndInit();
                if (bmp.CanFreeze)
                {
                    bmp.Freeze();
                }
                return bmp;
            }
            catch
            {
                return null;
            }
        }

        private static BitmapImage LoadSpriteBitmap()
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string[] candidates = new string[]
            {
                System.IO.Path.GetFullPath(System.IO.Path.Combine(baseDir, "assets", "femme-sprite.png")),
                System.IO.Path.GetFullPath(System.IO.Path.Combine(baseDir, "..", "assets", "femme-sprite.png"))
            };

            for (int i = 0; i < candidates.Length; i++)
            {
                string path = candidates[i];
                if (File.Exists(path))
                {
                    try
                    {
                        BitmapImage bmp = new BitmapImage();
                        bmp.BeginInit();
                        bmp.CacheOption = BitmapCacheOption.OnLoad;
                        bmp.UriSource = new Uri(path, UriKind.Absolute);
                        bmp.EndInit();
                        bmp.Freeze();
                        return bmp;
                    }
                    catch
                    {
                        // Continue to next candidate or fallback.
                    }
                }
            }
            return null;
        }

        private bool HasClipsWithStyle(string styleName)
        {
            for (int i = 0; i < _clips.Count; i++)
            {
                if (string.Equals(_clips[i].Style, styleName, StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
            return false;
        }

        private void BuildContextMenu()
        {
            ContextMenu menu = new ContextMenu();

            _menuStatusHeader = new MenuItem();
            _menuStatusHeader.Header = "Femme Pet (Antigravity)";
            _menuStatusHeader.IsEnabled = false;
            menu.Items.Add(_menuStatusHeader);

            menu.Items.Add(new Separator());

            MenuItem patItem = new MenuItem();
            patItem.Header = "Pat Femme";
            patItem.Click += delegate
            {
                TriggerPatReaction();
            };
            menu.Items.Add(patItem);

            MenuItem scaleMenu = new MenuItem();
            scaleMenu.Header = "Scale";
            double[] scales = new double[] { 0.6, 0.8, 1.0, 1.25, 1.5, 2.0 };
            for (int i = 0; i < scales.Length; i++)
            {
                double val = scales[i];
                MenuItem item = new MenuItem();
                item.Header = val.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture) + "x";
                item.IsCheckable = true;
                item.Click += delegate
                {
                    SetScale(val);
                };
                _scaleMenuItems[val] = item;
                scaleMenu.Items.Add(item);
            }
            menu.Items.Add(scaleMenu);

            _menuAutoWalk = new MenuItem();
            _menuAutoWalk.Header = "Auto Walk";
            _menuAutoWalk.IsCheckable = true;
            _menuAutoWalk.Click += delegate
            {
                lock (_sync)
                {
                    _config.AutoWalk = _menuAutoWalk.IsChecked;
                    _config.Save();
                }
            };
            menu.Items.Add(_menuAutoWalk);

            _menuTopmost = new MenuItem();
            _menuTopmost.Header = "Always on Top";
            _menuTopmost.IsCheckable = true;
            _menuTopmost.Click += delegate
            {
                lock (_sync)
                {
                    _config.Topmost = _menuTopmost.IsChecked;
                    _config.Save();
                }
                Topmost = _config.Topmost;
            };
            menu.Items.Add(_menuTopmost);

            _menuHideFullscreen = new MenuItem();
            _menuHideFullscreen.Header = "Hide on Fullscreen";
            _menuHideFullscreen.IsCheckable = true;
            _menuHideFullscreen.Click += delegate
            {
                lock (_sync)
                {
                    _config.HideOnFullscreen = _menuHideFullscreen.IsChecked;
                    _config.Save();
                }
                UpdateVisibilityState();
            };
            menu.Items.Add(_menuHideFullscreen);

            MenuItem bubbleMenu = new MenuItem();
            bubbleMenu.Header = "Bubble Mode";
            AddBubbleModeOption(bubbleMenu, "Always", "always");
            AddBubbleModeOption(bubbleMenu, "Working Only", "working");
            AddBubbleModeOption(bubbleMenu, "Off", "off");
            menu.Items.Add(bubbleMenu);

            MenuItem styleMenu = new MenuItem();
            styleMenu.Header = "Animation Style";
            bool includeFanart = HasClipsWithStyle("fanart");
            for (int i = 0; i < StyleMenuOptions.Length; i++)
            {
                string modeValue = StyleMenuOptions[i].Key;
                if (string.Equals(modeValue, "fanart", StringComparison.OrdinalIgnoreCase) && !includeFanart)
                {
                    continue;
                }
                AddStyleModeOption(styleMenu, StyleMenuOptions[i].Value, modeValue);
            }
            menu.Items.Add(styleMenu);

            MenuItem nextAnimItem = new MenuItem();
            nextAnimItem.Header = "Next Animation";
            nextAnimItem.Click += delegate
            {
                AdvanceToNextMatchingClip();
            };
            menu.Items.Add(nextAnimItem);

            menu.Items.Add(new Separator());

            MenuItem resetPosItem = new MenuItem();
            resetPosItem.Header = "Reset Position";
            resetPosItem.Click += delegate
            {
                ResetPosition();
            };
            menu.Items.Add(resetPosItem);

            MenuItem hideItem = new MenuItem();
            hideItem.Header = "Hide (Win+Alt+F)";
            hideItem.Click += delegate
            {
                SetUserEnabled(false);
            };
            menu.Items.Add(hideItem);

            MenuItem quitItem = new MenuItem();
            quitItem.Header = "Quit";
            quitItem.Click += delegate
            {
                RequestQuit();
            };
            menu.Items.Add(quitItem);

            menu.Opened += delegate
            {
                SyncContextMenuState();
            };

            ContextMenu = menu;
        }

        private void AddBubbleModeOption(MenuItem parent, string title, string modeValue)
        {
            MenuItem item = new MenuItem();
            item.Header = title;
            item.IsCheckable = true;
            item.Click += delegate
            {
                lock (_sync)
                {
                    _config.BubbleMode = modeValue;
                    _config.Save();
                }
                ApplyScaleAndBubble();
            };
            _bubbleMenuItems[modeValue] = item;
            parent.Items.Add(item);
        }

        private void AddStyleModeOption(MenuItem parent, string title, string modeValue)
        {
            MenuItem item = new MenuItem();
            item.Header = title;
            item.IsCheckable = true;
            item.Click += delegate
            {
                SetStyleMode(modeValue);
            };
            _styleMenuItems[modeValue] = item;
            parent.Items.Add(item);
        }

        private void SyncContextMenuState()
        {
            PetState currentState;
            string currentEmotion;
            double currentScale;
            bool autoWalk;
            bool topmost;
            bool hideFs;
            string bubbleMode;
            string styleMode;

            lock (_sync)
            {
                currentState = _state;
                currentEmotion = _emotion;
                currentScale = _config.Scale;
                autoWalk = _config.AutoWalk;
                topmost = _config.Topmost;
                hideFs = _config.HideOnFullscreen;
                bubbleMode = _config.BubbleMode;
                styleMode = _config.StyleMode;
            }

            if (string.IsNullOrEmpty(currentEmotion))
            {
                currentEmotion = DefaultEmotionForState(currentState);
            }
            _menuStatusHeader.Header = "Femme Pet (" + FormatStateName(currentState) + " \u00b7 " + currentEmotion + ")";
            _menuAutoWalk.IsChecked = autoWalk;
            _menuTopmost.IsChecked = topmost;
            _menuHideFullscreen.IsChecked = hideFs;

            foreach (KeyValuePair<double, MenuItem> kv in _scaleMenuItems)
            {
                kv.Value.IsChecked = Math.Abs(kv.Key - currentScale) < 0.02;
            }
            foreach (KeyValuePair<string, MenuItem> kv in _bubbleMenuItems)
            {
                kv.Value.IsChecked = string.Equals(kv.Key, bubbleMode, StringComparison.OrdinalIgnoreCase);
            }
            string normalizedStyleMode = NormalizeStyleModeString(styleMode);
            foreach (KeyValuePair<string, MenuItem> kv in _styleMenuItems)
            {
                kv.Value.IsChecked = string.Equals(kv.Key, normalizedStyleMode, StringComparison.OrdinalIgnoreCase);
            }
        }

        private void InitializeTrayIcon()
        {
            if (_trayIcon != null)
            {
                return;
            }

            try
            {
                _trayIconHandle = CreateTrayIconHandle();
                _trayMenu = new WinForms.ContextMenuStrip();

                _trayStatusHeader = new WinForms.ToolStripMenuItem("Femme Pet (Antigravity)");
                _trayStatusHeader.Enabled = false;
                _trayMenu.Items.Add(_trayStatusHeader);

                _trayMenu.Items.Add(new WinForms.ToolStripSeparator());

                _trayToggleVisible = new WinForms.ToolStripMenuItem("Hide (Win+Alt+F)");
                _trayToggleVisible.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(ToggleVisibility));
                };
                _trayMenu.Items.Add(_trayToggleVisible);

                WinForms.ToolStripMenuItem trayPatItem = new WinForms.ToolStripMenuItem("Pat Femme");
                trayPatItem.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(TriggerPatReaction));
                };
                _trayMenu.Items.Add(trayPatItem);

                WinForms.ToolStripMenuItem trayScaleMenu = new WinForms.ToolStripMenuItem("Scale");
                double[] scales = new double[] { 0.6, 0.8, 1.0, 1.25, 1.5, 2.0 };
                for (int i = 0; i < scales.Length; i++)
                {
                    double val = scales[i];
                    WinForms.ToolStripMenuItem item = new WinForms.ToolStripMenuItem(
                        val.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture) + "x");
                    item.Click += delegate
                    {
                        Dispatcher.BeginInvoke(new Action(delegate { SetScale(val); }));
                    };
                    _trayScaleItems[val] = item;
                    trayScaleMenu.DropDownItems.Add(item);
                }
                _trayMenu.Items.Add(trayScaleMenu);

                _trayAutoWalk = new WinForms.ToolStripMenuItem("Auto Walk");
                _trayAutoWalk.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(delegate
                    {
                        lock (_sync)
                        {
                            _config.AutoWalk = !_config.AutoWalk;
                            _config.Save();
                        }
                    }));
                };
                _trayMenu.Items.Add(_trayAutoWalk);

                _trayTopmost = new WinForms.ToolStripMenuItem("Always on Top");
                _trayTopmost.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(delegate
                    {
                        bool nextTopmost;
                        lock (_sync)
                        {
                            _config.Topmost = !_config.Topmost;
                            nextTopmost = _config.Topmost;
                            _config.Save();
                        }
                        Topmost = nextTopmost;
                    }));
                };
                _trayMenu.Items.Add(_trayTopmost);

                _trayHideFullscreen = new WinForms.ToolStripMenuItem("Hide on Fullscreen");
                _trayHideFullscreen.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(delegate
                    {
                        lock (_sync)
                        {
                            _config.HideOnFullscreen = !_config.HideOnFullscreen;
                            _config.Save();
                        }
                        UpdateVisibilityState();
                    }));
                };
                _trayMenu.Items.Add(_trayHideFullscreen);

                WinForms.ToolStripMenuItem trayBubbleMenu = new WinForms.ToolStripMenuItem("Bubble Mode");
                AddTrayBubbleOption(trayBubbleMenu, "Always", "always");
                AddTrayBubbleOption(trayBubbleMenu, "Working Only", "working");
                AddTrayBubbleOption(trayBubbleMenu, "Off", "off");
                _trayMenu.Items.Add(trayBubbleMenu);

                WinForms.ToolStripMenuItem trayStyleMenu = new WinForms.ToolStripMenuItem("Animation Style");
                bool includeFanart = HasClipsWithStyle("fanart");
                for (int i = 0; i < StyleMenuOptions.Length; i++)
                {
                    string modeValue = StyleMenuOptions[i].Key;
                    if (string.Equals(modeValue, "fanart", StringComparison.OrdinalIgnoreCase) && !includeFanart)
                    {
                        continue;
                    }
                    AddTrayStyleOption(trayStyleMenu, StyleMenuOptions[i].Value, modeValue);
                }
                _trayMenu.Items.Add(trayStyleMenu);

                WinForms.ToolStripMenuItem trayNextAnim = new WinForms.ToolStripMenuItem("Next Animation");
                trayNextAnim.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(AdvanceToNextMatchingClip));
                };
                _trayMenu.Items.Add(trayNextAnim);

                _trayMenu.Items.Add(new WinForms.ToolStripSeparator());

                WinForms.ToolStripMenuItem trayResetPos = new WinForms.ToolStripMenuItem("Reset Position");
                trayResetPos.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(ResetPosition));
                };
                _trayMenu.Items.Add(trayResetPos);

                WinForms.ToolStripMenuItem trayQuit = new WinForms.ToolStripMenuItem("Quit");
                trayQuit.Click += delegate
                {
                    Dispatcher.BeginInvoke(new Action(RequestQuit));
                };
                _trayMenu.Items.Add(trayQuit);

                _trayMenu.Opening += delegate
                {
                    SyncTrayMenuState();
                };

                _trayIcon = new WinForms.NotifyIcon();
                _trayIcon.Icon = _trayIconHandle;
                _trayIcon.Text = "Femme Soule - Antigravity Pet";
                _trayIcon.ContextMenuStrip = _trayMenu;
                _trayIcon.MouseClick += delegate(object sender, WinForms.MouseEventArgs e)
                {
                    if (e.Button == WinForms.MouseButtons.Left)
                    {
                        Dispatcher.BeginInvoke(new Action(delegate
                        {
                            bool wasEnabled;
                            lock (_sync)
                            {
                                wasEnabled = _config.Enabled;
                            }
                            if (!wasEnabled)
                            {
                                SetUserEnabled(true);
                            }
                            else
                            {
                                TriggerPatReaction();
                            }
                        }));
                    }
                };
                _trayIcon.DoubleClick += delegate
                {
                    Dispatcher.BeginInvoke(new Action(ToggleVisibility));
                };
                _trayIcon.Visible = true;
            }
            catch
            {
                DisposeTrayIcon();
            }
        }

        private void AddTrayBubbleOption(WinForms.ToolStripMenuItem parent, string title, string modeValue)
        {
            WinForms.ToolStripMenuItem item = new WinForms.ToolStripMenuItem(title);
            item.Click += delegate
            {
                Dispatcher.BeginInvoke(new Action(delegate
                {
                    lock (_sync)
                    {
                        _config.BubbleMode = modeValue;
                        _config.Save();
                    }
                    ApplyScaleAndBubble();
                }));
            };
            _trayBubbleItems[modeValue] = item;
            parent.DropDownItems.Add(item);
        }

        private void AddTrayStyleOption(WinForms.ToolStripMenuItem parent, string title, string modeValue)
        {
            WinForms.ToolStripMenuItem item = new WinForms.ToolStripMenuItem(title);
            item.Click += delegate
            {
                Dispatcher.BeginInvoke(new Action(delegate
                {
                    SetStyleMode(modeValue);
                }));
            };
            _trayStyleItems[modeValue] = item;
            parent.DropDownItems.Add(item);
        }

        private void SyncTrayMenuState()
        {
            if (_trayMenu == null)
            {
                return;
            }

            PetState currentState;
            string currentEmotion;
            bool enabled;
            double currentScale;
            bool autoWalk;
            bool topmost;
            bool hideFs;
            string bubbleMode;
            string styleMode;

            lock (_sync)
            {
                currentState = _state;
                currentEmotion = _emotion;
                enabled = _config.Enabled;
                currentScale = _config.Scale;
                autoWalk = _config.AutoWalk;
                topmost = _config.Topmost;
                hideFs = _config.HideOnFullscreen;
                bubbleMode = _config.BubbleMode;
                styleMode = _config.StyleMode;
            }

            if (string.IsNullOrEmpty(currentEmotion))
            {
                currentEmotion = DefaultEmotionForState(currentState);
            }

            _trayStatusHeader.Text = "Femme Pet (" + FormatStateName(currentState) + " \u00b7 " + currentEmotion + ")";
            _trayToggleVisible.Text = enabled ? "Hide (Win+Alt+F)" : "Show (Win+Alt+F)";
            _trayAutoWalk.Checked = autoWalk;
            _trayTopmost.Checked = topmost;
            _trayHideFullscreen.Checked = hideFs;

            foreach (KeyValuePair<double, WinForms.ToolStripMenuItem> kv in _trayScaleItems)
            {
                kv.Value.Checked = Math.Abs(kv.Key - currentScale) < 0.02;
            }
            foreach (KeyValuePair<string, WinForms.ToolStripMenuItem> kv in _trayBubbleItems)
            {
                kv.Value.Checked = string.Equals(kv.Key, bubbleMode, StringComparison.OrdinalIgnoreCase);
            }
            string normalizedStyleMode = NormalizeStyleModeString(styleMode);
            foreach (KeyValuePair<string, WinForms.ToolStripMenuItem> kv in _trayStyleItems)
            {
                kv.Value.Checked = string.Equals(kv.Key, normalizedStyleMode, StringComparison.OrdinalIgnoreCase);
            }
        }

        private System.Drawing.Icon CreateTrayIconHandle()
        {
            using (System.Drawing.Bitmap canvas = new System.Drawing.Bitmap(32, 32, System.Drawing.Imaging.PixelFormat.Format32bppArgb))
            {
                using (System.Drawing.Graphics g = System.Drawing.Graphics.FromImage(canvas))
                {
                    g.Clear(System.Drawing.Color.Transparent);
                    g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;

                    bool drewSprite = false;
                    BitmapSource sourceFrame = null;
                    if (_activeClip != null && _activeClip.Frames.Count > 0)
                    {
                        sourceFrame = _activeClip.Frames[0];
                    }
                    else
                    {
                        sourceFrame = LoadSpriteBitmap();
                    }

                    if (sourceFrame != null && sourceFrame.PixelWidth > 0 && sourceFrame.PixelHeight > 0)
                    {
                        try
                        {
                            using (MemoryStream ms = new MemoryStream())
                            {
                                PngBitmapEncoder enc = new PngBitmapEncoder();
                                enc.Frames.Add(BitmapFrame.Create(sourceFrame));
                                enc.Save(ms);
                                ms.Position = 0;

                                using (System.Drawing.Image srcImg = System.Drawing.Image.FromStream(ms))
                                {
                                    double scale = Math.Min(30.0 / srcImg.Width, 30.0 / srcImg.Height);
                                    float drawW = (float)Math.Max(1.0, srcImg.Width * scale);
                                    float drawH = (float)Math.Max(1.0, srcImg.Height * scale);
                                    float x = (32.0f - drawW) * 0.5f;
                                    float y = (32.0f - drawH) * 0.5f;
                                    g.DrawImage(srcImg, x, y, drawW, drawH);
                                    drewSprite = true;
                                }
                            }
                        }
                        catch
                        {
                            drewSprite = false;
                        }
                    }

                    if (!drewSprite)
                    {
                        using (System.Drawing.SolidBrush bgBrush = new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(255, 24, 16, 28)))
                        using (System.Drawing.Pen ringPen = new System.Drawing.Pen(System.Drawing.Color.FromArgb(255, 244, 114, 182), 2.5f))
                        using (System.Drawing.SolidBrush starBrush = new System.Drawing.SolidBrush(System.Drawing.Color.FromArgb(255, 251, 113, 133)))
                        using (System.Drawing.Font f = new System.Drawing.Font("Segoe UI Symbol", 15.0f, System.Drawing.FontStyle.Bold, System.Drawing.GraphicsUnit.Pixel))
                        using (System.Drawing.StringFormat sf = new System.Drawing.StringFormat())
                        {
                            sf.Alignment = System.Drawing.StringAlignment.Center;
                            sf.LineAlignment = System.Drawing.StringAlignment.Center;
                            g.FillEllipse(bgBrush, 2, 2, 28, 28);
                            g.DrawEllipse(ringPen, 2, 2, 28, 28);
                            g.DrawString("\u2726", f, starBrush, new System.Drawing.RectangleF(0, 0, 32, 32), sf);
                        }
                    }
                }

                IntPtr hIcon = canvas.GetHicon();
                try
                {
                    using (System.Drawing.Icon tempIcon = System.Drawing.Icon.FromHandle(hIcon))
                    {
                        return (System.Drawing.Icon)tempIcon.Clone();
                    }
                }
                finally
                {
                    NativeMethods.DestroyIcon(hIcon);
                }
            }
        }

        private void DisposeTrayIcon()
        {
            if (_trayIcon != null)
            {
                try
                {
                    _trayIcon.Visible = false;
                    _trayIcon.Dispose();
                }
                catch
                {
                    // Ignore tray dispose failures on shutdown.
                }
                _trayIcon = null;
            }
            if (_trayMenu != null)
            {
                try
                {
                    _trayMenu.Dispose();
                }
                catch
                {
                    // Ignore.
                }
                _trayMenu = null;
            }
            if (_trayIconHandle != null)
            {
                try
                {
                    _trayIconHandle.Dispose();
                }
                catch
                {
                    // Ignore.
                }
                _trayIconHandle = null;
            }
        }

        private void SetStyleMode(string modeValue)
        {
            string normalized = NormalizeStyleModeString(modeValue);
            lock (_sync)
            {
                _config.StyleMode = normalized;
                _config.Save();
            }
            RefreshClipForCurrentMood(true);
        }

        private void CycleStyleMode()
        {
            string current;
            lock (_sync)
            {
                current = _config.StyleMode;
            }

            string[] order = HasClipsWithStyle("fanart")
                ? new string[] { "mixed", "official", "chibi", "animated", "fanart" }
                : new string[] { "mixed", "official", "chibi", "animated" };

            int nextIdx = 0;
            for (int i = 0; i < order.Length; i++)
            {
                if (string.Equals(order[i], current, StringComparison.OrdinalIgnoreCase))
                {
                    nextIdx = (i + 1) % order.Length;
                    break;
                }
            }
            SetStyleMode(order[nextIdx]);
        }

        private static string NormalizeStyleModeString(string raw)
        {
            return PetConfig.NormalizeStyle(raw);
        }

        private static SpriteStyleMode ParseStyleMode(string raw)
        {
            string norm = NormalizeStyleModeString(raw);
            if (norm == "official")
            {
                return SpriteStyleMode.Official;
            }
            if (norm == "chibi")
            {
                return SpriteStyleMode.Chibi;
            }
            if (norm == "animated")
            {
                return SpriteStyleMode.Animated;
            }
            if (norm == "fanart")
            {
                return SpriteStyleMode.Fanart;
            }
            return SpriteStyleMode.Mixed;
        }

        private static string GetMoodKey(PetState state, bool walkingNow)
        {
            if (walkingNow && state == PetState.Idle)
            {
                return "walk";
            }

            switch (state)
            {
                case PetState.Working:
                    return "working";
                case PetState.Background:
                    return "background";
                case PetState.NeedsInput:
                    return "needs_input";
                case PetState.Ready:
                    return "ready";
                case PetState.Blocked:
                    return "blocked";
                case PetState.Sleeping:
                    return "sleeping";
                default:
                    return "idle";
            }
        }

        private static string DefaultEmotionForState(PetState state)
        {
            switch (state)
            {
                case PetState.Working:
                    return "coding";
                case PetState.Background:
                    return "calm";
                case PetState.NeedsInput:
                    return "pleading";
                case PetState.Ready:
                    return "celebrate";
                case PetState.Blocked:
                    return "shocked";
                case PetState.Sleeping:
                    return "sleepy";
                default:
                    return "calm";
            }
        }

        private static bool ClipMatchesStyleMode(AnimationClip clip, SpriteStyleMode styleMode)
        {
            if (clip == null)
            {
                return false;
            }
            switch (styleMode)
            {
                case SpriteStyleMode.Mixed:
                    return true;
                case SpriteStyleMode.Official:
                    return string.Equals(clip.Style, "official", StringComparison.OrdinalIgnoreCase) ||
                           string.Equals(clip.Style, "full", StringComparison.OrdinalIgnoreCase);
                case SpriteStyleMode.Chibi:
                    return string.Equals(clip.Style, "chibi", StringComparison.OrdinalIgnoreCase) ||
                           string.Equals(clip.Style, "animated", StringComparison.OrdinalIgnoreCase);
                case SpriteStyleMode.Animated:
                    return string.Equals(clip.Style, "animated", StringComparison.OrdinalIgnoreCase);
                case SpriteStyleMode.Fanart:
                    return string.Equals(clip.Style, "fanart", StringComparison.OrdinalIgnoreCase);
                default:
                    return true;
            }
        }

        private bool HasMoodAndEmotionMatch(string moodKey, string emotionKey, SpriteStyleMode styleMode)
        {
            if (string.IsNullOrEmpty(moodKey) || string.IsNullOrEmpty(emotionKey))
            {
                return false;
            }
            for (int i = 0; i < _clips.Count; i++)
            {
                AnimationClip clip = _clips[i];
                if (ClipMatchesStyleMode(clip, styleMode) &&
                    clip.Moods.Contains(moodKey) &&
                    clip.Emotions.Contains(emotionKey))
                {
                    return true;
                }
            }
            return false;
        }

        private string GetEffectiveEmotionKey(PetState state, string rawEmotion, bool walkingNow, SpriteStyleMode styleMode)
        {
            if (walkingNow && state == PetState.Idle)
            {
                if (HasMoodAndEmotionMatch("walk", "action", styleMode))
                {
                    return "action";
                }
                if (HasMoodAndEmotionMatch("walk", "curious", styleMode))
                {
                    return "curious";
                }
                return string.Empty;
            }
            return string.IsNullOrEmpty(rawEmotion) ? DefaultEmotionForState(state) : rawEmotion;
        }

        private static string AliasEmotion(string emotionKey)
        {
            if (string.IsNullOrEmpty(emotionKey))
            {
                return string.Empty;
            }
            switch (emotionKey.Trim().ToLowerInvariant())
            {
                case "celebrating":
                case "completed":
                    return "celebrate";
                case "error":
                case "blocked":
                    return "shocked";
                case "needs_input":
                    return "pleading";
                case "planning":
                case "verifying":
                    return "thinking";
                case "searching":
                    return "reading";
                case "testing":
                case "building":
                case "executing":
                    return "action";
                case "resting":
                case "background":
                    return "calm";
                case "ready":
                    return "curious";
                default:
                    return string.Empty;
            }
        }

        private List<AnimationClip> GetMatchingClips(string moodKey, string emotionKey, SpriteStyleMode styleMode)
        {
            List<AnimationClip> result = new List<AnimationClip>();
            if (_clips.Count == 0)
            {
                return result;
            }

            bool hasEmotion = !string.IsNullOrEmpty(emotionKey);
            string aliasEmotion = hasEmotion ? AliasEmotion(emotionKey) : string.Empty;

            // 1. StyleMode + Mood + Emotion (with optional alias fallback)
            if (hasEmotion)
            {
                for (int i = 0; i < _clips.Count; i++)
                {
                    AnimationClip clip = _clips[i];
                    if (ClipMatchesStyleMode(clip, styleMode) &&
                        clip.Moods.Contains(moodKey) &&
                        clip.Emotions.Contains(emotionKey))
                    {
                        result.Add(clip);
                    }
                }
                if (result.Count > 0)
                {
                    return result;
                }

                if (!string.IsNullOrEmpty(aliasEmotion))
                {
                    for (int i = 0; i < _clips.Count; i++)
                    {
                        AnimationClip clip = _clips[i];
                        if (ClipMatchesStyleMode(clip, styleMode) &&
                            clip.Moods.Contains(moodKey) &&
                            clip.Emotions.Contains(aliasEmotion))
                        {
                            result.Add(clip);
                        }
                    }
                    if (result.Count > 0)
                    {
                        return result;
                    }
                }

                // 2. StyleMode + Emotion (cross-mood emotion match)
                for (int i = 0; i < _clips.Count; i++)
                {
                    AnimationClip clip = _clips[i];
                    if (ClipMatchesStyleMode(clip, styleMode) &&
                        clip.Emotions.Contains(emotionKey))
                    {
                        result.Add(clip);
                    }
                }
                if (result.Count > 0)
                {
                    return result;
                }

                if (!string.IsNullOrEmpty(aliasEmotion))
                {
                    for (int i = 0; i < _clips.Count; i++)
                    {
                        AnimationClip clip = _clips[i];
                        if (ClipMatchesStyleMode(clip, styleMode) &&
                            clip.Emotions.Contains(aliasEmotion))
                        {
                            result.Add(clip);
                        }
                    }
                    if (result.Count > 0)
                    {
                        return result;
                    }
                }
            }

            // 3. Fallback: StyleMode + Mood
            for (int i = 0; i < _clips.Count; i++)
            {
                AnimationClip clip = _clips[i];
                if (ClipMatchesStyleMode(clip, styleMode) &&
                    clip.Moods.Contains(moodKey))
                {
                    result.Add(clip);
                }
            }
            if (result.Count > 0)
            {
                return result;
            }

            // 4. Fallback: StyleMode across any mood (keeps selected style intact when possible)
            if (styleMode != SpriteStyleMode.Mixed)
            {
                for (int i = 0; i < _clips.Count; i++)
                {
                    if (ClipMatchesStyleMode(_clips[i], styleMode))
                    {
                        result.Add(_clips[i]);
                    }
                }
                if (result.Count > 0)
                {
                    return result;
                }

                // 5. Fallback: Mood across any style (mixed fallback)
                for (int i = 0; i < _clips.Count; i++)
                {
                    if (_clips[i].Moods.Contains(moodKey))
                    {
                        result.Add(_clips[i]);
                    }
                }
                if (result.Count > 0)
                {
                    return result;
                }
            }

            // 6. Fallback: all clips
            result.AddRange(_clips);
            return result;
        }

        private AnimationClip PickClipFromPool(List<AnimationClip> pool, AnimationClip currentClip, bool avoidCurrent)
        {
            if (pool == null || pool.Count == 0)
            {
                return null;
            }
            if (avoidCurrent && currentClip != null)
            {
                List<AnimationClip> others = new List<AnimationClip>(pool.Count);
                for (int i = 0; i < pool.Count; i++)
                {
                    if (!object.ReferenceEquals(pool[i], currentClip))
                    {
                        others.Add(pool[i]);
                    }
                }
                if (others.Count > 0)
                {
                    return others[_rng.Next(others.Count)];
                }
                return null;
            }
            return pool[_rng.Next(pool.Count)];
        }

        private AnimationClip SelectClipForMood(string moodKey, string emotionKey, SpriteStyleMode styleMode, AnimationClip currentClip, bool avoidCurrent)
        {
            List<AnimationClip> matching = GetMatchingClips(moodKey, emotionKey, styleMode);
            if (matching.Count == 0)
            {
                return null;
            }
            if (matching.Count == 1)
            {
                return matching[0];
            }

            if (styleMode == SpriteStyleMode.Mixed)
            {
                List<AnimationClip> animatedPool = new List<AnimationClip>(matching.Count);
                List<AnimationClip> staticPool = new List<AnimationClip>(matching.Count);
                for (int i = 0; i < matching.Count; i++)
                {
                    AnimationClip clip = matching[i];
                    if (clip.Frames.Count > 1 || string.Equals(clip.Style, "animated", StringComparison.OrdinalIgnoreCase))
                    {
                        animatedPool.Add(clip);
                    }
                    else
                    {
                        staticPool.Add(clip);
                    }
                }

                if (animatedPool.Count > 0 && staticPool.Count > 0)
                {
                    // Favor animated GIFs ~80% of the time while sprinkling official/cutout frames ~20%.
                    bool preferAnimated = (_rng.NextDouble() < 0.80);
                    List<AnimationClip> chosenPool = preferAnimated ? animatedPool : staticPool;
                    List<AnimationClip> fallbackPool = preferAnimated ? staticPool : animatedPool;

                    AnimationClip chosen = PickClipFromPool(chosenPool, currentClip, avoidCurrent);
                    if (chosen != null)
                    {
                        return chosen;
                    }

                    AnimationClip fallback = PickClipFromPool(fallbackPool, currentClip, avoidCurrent);
                    if (fallback != null)
                    {
                        return fallback;
                    }

                    return chosenPool[_rng.Next(chosenPool.Count)];
                }
            }

            AnimationClip picked = PickClipFromPool(matching, currentClip, avoidCurrent);
            return picked != null ? picked : matching[_rng.Next(matching.Count)];
        }

        private void RefreshClipForCurrentMood(bool forceSwitch)
        {
            DateTime now = DateTime.UtcNow;
            PetState state;
            string emotion;
            SpriteStyleMode styleMode;
            lock (_sync)
            {
                state = _state;
                emotion = _emotion;
                styleMode = ParseStyleMode(_config.StyleMode);
            }
            bool walkingNow = (now < _walkUntilUtc && !_isDragging && state == PetState.Idle);
            string moodKey = GetMoodKey(state, walkingNow);
            string emotionKey = GetEffectiveEmotionKey(state, emotion, walkingNow, styleMode);
            ApplyMoodAndStyle(moodKey, emotionKey, styleMode, now, forceSwitch);
        }

        private void AdvanceToNextMatchingClip()
        {
            DateTime now = DateTime.UtcNow;
            PetState state;
            string emotion;
            SpriteStyleMode styleMode;
            lock (_sync)
            {
                state = _state;
                emotion = _emotion;
                styleMode = ParseStyleMode(_config.StyleMode);
            }
            bool walkingNow = (now < _walkUntilUtc && !_isDragging && state == PetState.Idle);
            string moodKey = GetMoodKey(state, walkingNow);
            string emotionKey = GetEffectiveEmotionKey(state, emotion, walkingNow, styleMode);

            List<AnimationClip> matching = GetMatchingClips(moodKey, emotionKey, styleMode);
            if (matching.Count == 0)
            {
                return;
            }

            int nextIdx = 0;
            if (_activeClip != null)
            {
                for (int i = 0; i < matching.Count; i++)
                {
                    if (object.ReferenceEquals(matching[i], _activeClip))
                    {
                        nextIdx = (i + 1) % matching.Count;
                        break;
                    }
                }
            }

            ActivateClip(matching[nextIdx], moodKey, emotionKey, styleMode, now);
        }

        private void ApplyMoodAndStyle(string moodKey, string emotionKey, SpriteStyleMode styleMode, DateTime now, bool forceSwitch)
        {
            bool moodChanged = !string.Equals(moodKey, _activeMoodKey, StringComparison.OrdinalIgnoreCase);
            bool emotionChanged = !string.Equals(emotionKey, _activeEmotionKey, StringComparison.OrdinalIgnoreCase);
            bool styleChanged = (styleMode != _activeStyleMode);
            bool dueForRotation = (now >= _nextClipRotateUtc);

            if (!forceSwitch && !moodChanged && !emotionChanged && !styleChanged && !dueForRotation && _activeClip != null)
            {
                return;
            }

            List<AnimationClip> matching = GetMatchingClips(moodKey, emotionKey, styleMode);
            if (matching.Count == 0)
            {
                _activeMoodKey = moodKey;
                _activeEmotionKey = emotionKey;
                _activeStyleMode = styleMode;
                _nextClipRotateUtc = now.AddSeconds(ClipRotateSeconds);
                return;
            }

            bool currentIsValid = (_activeClip != null && matching.Contains(_activeClip));
            if (matching.Count == 1 && currentIsValid)
            {
                _activeMoodKey = moodKey;
                _activeEmotionKey = emotionKey;
                _activeStyleMode = styleMode;
                _nextClipRotateUtc = now.AddSeconds(ClipRotateSeconds);
                return;
            }

            bool avoidCurrent = forceSwitch || moodChanged || emotionChanged || styleChanged || dueForRotation;
            AnimationClip next = SelectClipForMood(moodKey, emotionKey, styleMode, _activeClip, avoidCurrent);
            ActivateClip(next, moodKey, emotionKey, styleMode, now);
        }

        private void ActivateClip(AnimationClip clip, string moodKey, string emotionKey, SpriteStyleMode styleMode, DateTime now)
        {
            _activeMoodKey = moodKey;
            _activeEmotionKey = emotionKey;
            _activeStyleMode = styleMode;
            _nextClipRotateUtc = now.AddSeconds(ClipRotateSeconds);

            if (clip == null || clip.Frames.Count == 0)
            {
                return;
            }

            bool clipChanged = !object.ReferenceEquals(_activeClip, clip);
            _activeClip = clip;
            if (clipChanged)
            {
                _activeFrameIndex = 0;
                _frameElapsedMs = 0.0;
            }
            else if (_activeFrameIndex >= clip.Frames.Count)
            {
                _activeFrameIndex = 0;
            }

            UpdateActiveClipSnapshot();
            ApplyActiveSpriteFrameAndHeight();
        }

        private void UpdateActiveClipSnapshot()
        {
            lock (_sync)
            {
                _activeClipIdSnapshot = _activeClip != null ? _activeClip.Id : string.Empty;
                _activeClipStyleSnapshot = _activeClip != null ? _activeClip.Style : string.Empty;
                _activeClipRenderModeSnapshot = _activeClip != null ? _activeClip.RenderMode : "smooth";
            }
        }

        private void ApplyActiveSpriteFrameAndHeight()
        {
            if (_spriteImage == null || _activeClip == null || _activeClip.Frames.Count == 0)
            {
                return;
            }

            ApplySpriteScalingMode(_activeClip);

            double scale;
            lock (_sync)
            {
                scale = _config.Scale;
            }

            if (_activeFrameIndex < 0 || _activeFrameIndex >= _activeClip.Frames.Count)
            {
                _activeFrameIndex = 0;
            }

            BitmapSource frame = _activeClip.Frames[_activeFrameIndex];
            if (frame.PixelHeight > 0)
            {
                _spriteAspectRatio = (double)frame.PixelWidth / (double)frame.PixelHeight;
            }
            if (!object.ReferenceEquals(_spriteImage.Source, frame))
            {
                _spriteImage.Source = frame;
            }

            double targetHeight = _activeClip.TargetHeight * scale;
            if (Math.Abs(targetHeight - _lastAppliedSpriteHeight) > 0.25)
            {
                bool preserveBottom = _loadedOnce && !_isDragging && ActualHeight > 0 && !double.IsNaN(Top);
                double oldBottom = preserveBottom ? (Top + ActualHeight) : 0.0;

                _spriteImage.Height = targetHeight;
                _spriteImage.Width = double.NaN;
                _lastAppliedSpriteHeight = targetHeight;

                if (preserveBottom)
                {
                    UpdateLayout();
                    if (ActualHeight > 0)
                    {
                        Top = oldBottom - ActualHeight;
                        ClampWindowPositionAndSave(false);
                    }
                }
            }
        }

        private static int GetFrameDelayMs(AnimationClip clip, int frameIndex)
        {
            if (clip == null || clip.FrameDelaysMs.Count == 0)
            {
                return DefaultFrameDelayMs;
            }
            if (frameIndex < 0 || frameIndex >= clip.FrameDelaysMs.Count)
            {
                return DefaultFrameDelayMs;
            }
            int d = clip.FrameDelaysMs[frameIndex];
            return d > 0 ? Math.Max(MinFrameDelayMs, d) : DefaultFrameDelayMs;
        }

        private void AdvanceAnimationFrames(double dtSeconds)
        {
            if (_spriteImage == null || _activeClip == null || _activeClip.Frames.Count <= 1)
            {
                return;
            }

            _frameElapsedMs += dtSeconds * 1000.0;
            int delayMs = GetFrameDelayMs(_activeClip, _activeFrameIndex);
            int guard = 0;
            bool changed = false;

            while (_frameElapsedMs >= delayMs && guard < 16)
            {
                _frameElapsedMs -= delayMs;
                _activeFrameIndex = (_activeFrameIndex + 1) % _activeClip.Frames.Count;
                delayMs = GetFrameDelayMs(_activeClip, _activeFrameIndex);
                changed = true;
                guard++;
            }

            if (guard >= 16)
            {
                _frameElapsedMs = 0.0;
            }

            if (changed)
            {
                _spriteImage.Source = _activeClip.Frames[_activeFrameIndex];
            }
        }

        private void SetScale(double newScale)
        {
            lock (_sync)
            {
                _config.Scale = newScale;
                _config.Save();
            }
            ApplyScaleAndBubble();
            ClampWindowPositionAndSave(false);
        }

        private void ApplyScaleAndBubble()
        {
            double scale;
            string bubbleMode;
            PetState state;
            string emotion;
            string label;

            lock (_sync)
            {
                scale = _config.Scale;
                bubbleMode = _config.BubbleMode;
                state = _state;
                emotion = _emotion;
                label = _statusLabel;
            }

            double baseHeight = (_activeClip != null && _activeClip.TargetHeight > 0) ? _activeClip.TargetHeight : BaseSpriteHeight;
            double targetHeight = baseHeight * scale;
            double targetWidth = Math.Max(40.0, targetHeight * _spriteAspectRatio);

            if (_spriteImage != null)
            {
                bool preserveBottom = _loadedOnce && !_isDragging && ActualHeight > 0 && !double.IsNaN(Top);
                double oldBottom = preserveBottom ? (Top + ActualHeight) : 0.0;

                _spriteImage.Height = targetHeight;
                _spriteImage.Width = double.NaN;
                _lastAppliedSpriteHeight = targetHeight;

                if (preserveBottom)
                {
                    UpdateLayout();
                    if (ActualHeight > 0)
                    {
                        Top = oldBottom - ActualHeight;
                    }
                }
            }
            if (_fallbackSprite != null)
            {
                _fallbackSprite.Height = targetHeight;
                _fallbackSprite.Width = targetWidth;
            }

            _bubbleText.Text = string.IsNullOrEmpty(label) ? FormatStateName(state) : label;

            bool showBubble = false;
            if (string.Equals(bubbleMode, "always", StringComparison.OrdinalIgnoreCase))
            {
                showBubble = true;
            }
            else if (string.Equals(bubbleMode, "working", StringComparison.OrdinalIgnoreCase))
            {
                showBubble = (state == PetState.Working ||
                              state == PetState.Background ||
                              state == PetState.NeedsInput ||
                              state == PetState.Ready ||
                              state == PetState.Blocked);
            }

            _bubbleBorder.Visibility = showBubble ? Visibility.Visible : Visibility.Collapsed;
            UpdateStateColors(state, emotion);
        }

        private void UpdateStateColors(PetState state, string emotion)
        {
            // Drunken Goddess Reflux palette:
            // Card bg: #18101C, accents: neon pink #F472B6 / rose #FB7185,
            // amber #FBBF24 (warnings/thinking), emerald #34D399 (ready/cheers), crimson-rose #FB7185 (blocked)
            Color accent = Color.FromRgb(0xF4, 0x72, 0xB6);
            Color starColor = Color.FromRgb(0xFB, 0x71, 0x85);

            switch (state)
            {
                case PetState.Working:
                    accent = Color.FromRgb(0xF4, 0x72, 0xB6);
                    starColor = Color.FromRgb(0xFB, 0x71, 0x85);
                    break;
                case PetState.Background:
                    accent = Color.FromRgb(0xC0, 0x84, 0xFC);
                    starColor = Color.FromRgb(0xF4, 0x72, 0xB6);
                    break;
                case PetState.NeedsInput:
                    accent = Color.FromRgb(0xFB, 0xBF, 0x24);
                    starColor = Color.FromRgb(0xFB, 0xBF, 0x24);
                    break;
                case PetState.Ready:
                    accent = Color.FromRgb(0x34, 0xD3, 0x99);
                    starColor = Color.FromRgb(0x34, 0xD3, 0x99);
                    break;
                case PetState.Blocked:
                    accent = Color.FromRgb(0xFB, 0x71, 0x85);
                    starColor = Color.FromRgb(0xFB, 0x71, 0x85);
                    break;
                case PetState.Sleeping:
                    accent = Color.FromRgb(0x9F, 0x6B, 0x88);
                    starColor = Color.FromRgb(0xF4, 0x72, 0xB6);
                    break;
            }

            string normEmotion = string.IsNullOrEmpty(emotion) ? string.Empty : emotion.Trim().ToLowerInvariant();
            switch (normEmotion)
            {
                case "celebrate":
                case "celebrating":
                case "completed":
                    accent = Color.FromRgb(0x34, 0xD3, 0x99);
                    starColor = Color.FromRgb(0x34, 0xD3, 0x99);
                    break;
                case "shocked":
                case "blocked":
                case "error":
                    accent = Color.FromRgb(0xFB, 0x71, 0x85);
                    starColor = Color.FromRgb(0xFB, 0x71, 0x85);
                    break;
                case "pleading":
                case "needs_input":
                case "thinking":
                case "planning":
                case "verifying":
                    accent = Color.FromRgb(0xFB, 0xBF, 0x24);
                    starColor = Color.FromRgb(0xFB, 0xBF, 0x24);
                    break;
                case "calm":
                case "sleepy":
                case "resting":
                case "background":
                    accent = Color.FromRgb(0xC0, 0x84, 0xFC);
                    starColor = Color.FromRgb(0xF4, 0x72, 0xB6);
                    break;
                case "reading":
                case "searching":
                case "curious":
                case "ready":
                    accent = Color.FromRgb(0xF4, 0x72, 0xB6);
                    starColor = Color.FromRgb(0xFB, 0x71, 0x85);
                    break;
                case "coding":
                case "action":
                case "testing":
                case "building":
                case "executing":
                    accent = Color.FromRgb(0xFB, 0x71, 0x85);
                    starColor = Color.FromRgb(0xF4, 0x72, 0xB6);
                    break;
            }

            if (state == PetState.Blocked)
            {
                accent = Color.FromRgb(0xFB, 0x71, 0x85);
                starColor = Color.FromRgb(0xFB, 0x71, 0x85);
            }
            else if (state == PetState.Ready)
            {
                accent = Color.FromRgb(0x34, 0xD3, 0x99);
                starColor = Color.FromRgb(0x34, 0xD3, 0x99);
            }

            _bubbleBorder.BorderBrush = new SolidColorBrush(accent);
            _bubbleStar.Foreground = new SolidColorBrush(starColor);
        }

        private void OnSourceInitialized(object sender, EventArgs e)
        {
            WindowInteropHelper helper = new WindowInteropHelper(this);
            _hwnd = helper.Handle;
            _hwndSource = HwndSource.FromHwnd(_hwnd);
            if (_hwndSource != null)
            {
                _hwndSource.AddHook(WndProc);
            }

            // Hide from Alt-Tab and taskbar switcher using WS_EX_TOOLWINDOW.
            long exStyle = NativeMethods.GetWindowLongPtr(_hwnd, NativeMethods.GWL_EXSTYLE).ToInt64();
            exStyle |= NativeMethods.WS_EX_TOOLWINDOW;
            exStyle &= ~((long)NativeMethods.WS_EX_APPWINDOW);
            NativeMethods.SetWindowLongPtr(_hwnd, NativeMethods.GWL_EXSTYLE, new IntPtr(exStyle));

            // Global hotkey Win+Alt+F (non-fatal if already taken by OS or another app).
            _hotkeyRegistered = NativeMethods.RegisterHotKey(
                _hwnd,
                HotkeyId,
                NativeMethods.MOD_WIN | NativeMethods.MOD_ALT,
                NativeMethods.VK_F);
        }

        private void OnLoaded(object sender, RoutedEventArgs e)
        {
            if (!_loadedOnce)
            {
                _loadedOnce = true;
                UpdateLayout();
                RestoreOrDefaultPosition();
                UpdateVisibilityState();
            }
            EnsureBridgeAndTimerStarted();
        }

        public void InitializeHeadlessIfDisabled()
        {
            WindowInteropHelper helper = new WindowInteropHelper(this);
            helper.EnsureHandle();
            EnsureBridgeAndTimerStarted();
        }

        private void EnsureBridgeAndTimerStarted()
        {
            if (_bridgeStarted)
            {
                return;
            }
            _bridgeStarted = true;

            InitializeTrayIcon();
            BridgeFiles.WriteBridgeInfo(_token, BridgeFiles.DefaultPort, _pid);
            StartHttpServer();

            _lastTickUtc = DateTime.UtcNow;
            _animTimer = new DispatcherTimer(DispatcherPriority.Render);
            _animTimer.Interval = TimeSpan.FromMilliseconds(33);
            _animTimer.Tick += OnAnimationTick;
            _animTimer.Start();
        }

        public void Cleanup()
        {
            _shuttingDown = true;

            if (_animTimer != null)
            {
                _animTimer.Stop();
            }

            StopHttpServer();
            BridgeFiles.DeleteBridgeInfoIfOwned(_pid);
            DisposeTrayIcon();

            if (_hotkeyRegistered && _hwnd != IntPtr.Zero)
            {
                NativeMethods.UnregisterHotKey(_hwnd, HotkeyId);
                _hotkeyRegistered = false;
            }

            if (_hwndSource != null)
            {
                _hwndSource.RemoveHook(WndProc);
                _hwndSource = null;
            }

            try
            {
                lock (_sync)
                {
                    _config.Save();
                }
            }
            catch
            {
                // Best effort save on exit.
            }
        }

        private void OnClosing(object sender, System.ComponentModel.CancelEventArgs e)
        {
            Cleanup();
        }

        private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (msg == NativeMethods.WM_HOTKEY && wParam.ToInt32() == HotkeyId)
            {
                ToggleVisibility();
                handled = true;
            }
            return IntPtr.Zero;
        }

        private void GetDpiFactors(out double scaleFromDeviceX, out double scaleFromDeviceY)
        {
            scaleFromDeviceX = 1.0;
            scaleFromDeviceY = 1.0;
            PresentationSource source = PresentationSource.FromVisual(this);
            if (source != null && source.CompositionTarget != null)
            {
                Matrix m = source.CompositionTarget.TransformFromDevice;
                if (m.M11 > 0 && m.M22 > 0)
                {
                    scaleFromDeviceX = m.M11;
                    scaleFromDeviceY = m.M22;
                }
            }
        }

        private Rect GetCurrentWorkAreaDip()
        {
            double sx;
            double sy;
            GetDpiFactors(out sx, out sy);

            if (_hwnd != IntPtr.Zero)
            {
                IntPtr hMon = NativeMethods.MonitorFromWindow(_hwnd, NativeMethods.MONITOR_DEFAULTTONEAREST);
                if (hMon != IntPtr.Zero)
                {
                    NativeMethods.MONITORINFO mi = new NativeMethods.MONITORINFO();
                    mi.cbSize = Marshal.SizeOf(typeof(NativeMethods.MONITORINFO));
                    if (NativeMethods.GetMonitorInfo(hMon, ref mi))
                    {
                        double left = mi.rcWork.Left * sx;
                        double top = mi.rcWork.Top * sy;
                        double width = (mi.rcWork.Right - mi.rcWork.Left) * sx;
                        double height = (mi.rcWork.Bottom - mi.rcWork.Top) * sy;
                        return new Rect(left, top, width, height);
                    }
                }
            }

            return SystemParameters.WorkArea;
        }

        private Rect GetVirtualWorkBoundsDip()
        {
            double left = SystemParameters.VirtualScreenLeft;
            double top = SystemParameters.VirtualScreenTop;
            double width = SystemParameters.VirtualScreenWidth;
            double height = SystemParameters.VirtualScreenHeight;
            if (width <= 0 || height <= 0)
            {
                return SystemParameters.WorkArea;
            }
            return new Rect(left, top, width, height);
        }

        private void RestoreOrDefaultPosition()
        {
            double cfgLeft;
            double cfgTop;
            lock (_sync)
            {
                cfgLeft = _config.Left;
                cfgTop = _config.Top;
            }

            Rect work = SystemParameters.WorkArea;
            double w = ActualWidth > 10 ? ActualWidth : 150.0;
            double h = ActualHeight > 10 ? ActualHeight : 180.0;

            if (cfgLeft < 0 || cfgTop < 0)
            {
                Left = work.Right - w - 24.0;
                Top = work.Bottom - h - 8.0;
                lock (_sync)
                {
                    _config.Left = Left;
                    _config.Top = Top;
                    _config.Save();
                }
            }
            else
            {
                Left = cfgLeft;
                Top = cfgTop;
                ClampWindowPositionAndSave(true);
            }
        }

        private void ResetPosition()
        {
            Rect work = SystemParameters.WorkArea;
            double w = ActualWidth > 10 ? ActualWidth : 150.0;
            double h = ActualHeight > 10 ? ActualHeight : 180.0;

            Left = work.Right - w - 24.0;
            Top = work.Bottom - h - 8.0;

            lock (_sync)
            {
                _config.Left = -1;
                _config.Top = -1;
                _config.Save();
            }
        }

        private void ClampWindowPositionAndSave(bool saveConfig)
        {
            Rect bounds = GetVirtualWorkBoundsDip();
            double w = ActualWidth > 10 ? ActualWidth : 150.0;
            double h = ActualHeight > 10 ? ActualHeight : 180.0;
            double peekMargin = Math.Max(36.0, 42.0 * _config.Scale);

            double minLeft = bounds.Left - w + peekMargin;
            double maxLeft = bounds.Right - peekMargin;
            double minTop = bounds.Top;
            double maxTop = bounds.Bottom - Math.Min(h, 52.0);

            double newLeft = Left;
            double newTop = Top;
            if (newLeft < minLeft) newLeft = minLeft;
            if (newLeft > maxLeft) newLeft = maxLeft;
            if (newTop < minTop) newTop = minTop;
            if (newTop > maxTop) newTop = maxTop;

            Left = newLeft;
            Top = newTop;

            if (saveConfig)
            {
                lock (_sync)
                {
                    _config.Left = newLeft;
                    _config.Top = newTop;
                    _config.Save();
                }
            }
        }

        private void OnDragStart(object sender, MouseButtonEventArgs e)
        {
            if (e.ChangedButton != MouseButton.Left)
            {
                return;
            }

            IInputElement element = sender as IInputElement;
            if (element != null)
            {
                element.CaptureMouse();
            }

            NativeMethods.GetCursorPos(out _dragStartCursor);
            _dragStartLeft = Left;
            _dragStartTop = Top;
            _isDragging = true;
            _dragMoved = false;
            _walkUntilUtc = DateTime.MinValue;
            WakeFromSleepIfNeeded();
            e.Handled = true;
        }

        private void OnDragMove(object sender, MouseEventArgs e)
        {
            if (!_isDragging)
            {
                return;
            }

            NativeMethods.POINT cur;
            if (!NativeMethods.GetCursorPos(out cur))
            {
                return;
            }

            double sx;
            double sy;
            GetDpiFactors(out sx, out sy);

            double dx = (cur.X - _dragStartCursor.X) * sx;
            double dy = (cur.Y - _dragStartCursor.Y) * sy;

            if (Math.Abs(dx) > 2.0 || Math.Abs(dy) > 2.0)
            {
                _dragMoved = true;
            }

            Left = _dragStartLeft + dx;
            Top = _dragStartTop + dy;
            ClampWindowPositionAndSave(false);
        }

        private void OnDragEnd(object sender, MouseButtonEventArgs e)
        {
            if (!_isDragging)
            {
                return;
            }

            IInputElement element = sender as IInputElement;
            if (element != null && element.IsMouseCaptured)
            {
                element.ReleaseMouseCapture();
            }

            _isDragging = false;
            ClampWindowPositionAndSave(true);

            if (!_dragMoved)
            {
                TriggerPatReaction();
            }
            e.Handled = true;
        }

        private bool WakeFromSleepIfNeeded()
        {
            bool changed = false;
            DateTime now = DateTime.UtcNow;
            lock (_sync)
            {
                _lastActivityUtc = now;
                if (_state == PetState.Sleeping)
                {
                    _state = PetState.Idle;
                    _emotion = "curious";
                    _statusLabel = PickRandomQuip(WakeQuips, _statusLabel);
                    _stateChangedUtc = now;
                    _lastQuipUtc = now;
                    changed = true;
                }
            }
            if (changed)
            {
                ApplyScaleAndBubble();
                RefreshClipForCurrentMood(false);
            }
            return changed;
        }

        private void TriggerJumpBurst()
        {
            WakeFromSleepIfNeeded();
            _jumpUntilUtc = DateTime.UtcNow.AddMilliseconds(750);
        }

        private void TriggerPatReaction()
        {
            bool wokeFromSleep = WakeFromSleepIfNeeded();
            DateTime now = DateTime.UtcNow;
            _jumpUntilUtc = now.AddMilliseconds(750);

            if ((now - _lastPatUtc).TotalSeconds <= 8.0)
            {
                _patStreak++;
            }
            else
            {
                _patStreak = 1;
            }
            _lastPatUtc = now;

            if (wokeFromSleep)
            {
                return;
            }

            bool updateBubble = false;
            lock (_sync)
            {
                _lastActivityUtc = now;
                if (_state == PetState.Idle || _state == PetState.Ready)
                {
                    if (_patStreak >= 4)
                    {
                        _statusLabel = "Okay, one more cheers!";
                        _patStreak = 0;
                    }
                    else
                    {
                        _statusLabel = PickRandomQuip(PatQuips, _statusLabel);
                    }
                    if (_state == PetState.Idle)
                    {
                        _emotion = (_patStreak >= 2) ? "celebrate" : "curious";
                    }
                    _lastQuipUtc = now;
                    updateBubble = true;
                }
            }

            if (updateBubble)
            {
                ApplyScaleAndBubble();
                RefreshClipForCurrentMood(false);
            }
        }

        private void TriggerWalkBurst()
        {
            WakeFromSleepIfNeeded();
            lock (_sync)
            {
                if (_state != PetState.Idle)
                {
                    return;
                }
            }
            _walkDirection = (_rng.Next(2) == 0) ? -1.0 : 1.0;
            _walkUntilUtc = DateTime.UtcNow.AddSeconds(3.5);
        }

        private void SetUserEnabled(bool enabled)
        {
            lock (_sync)
            {
                _config.Enabled = enabled;
                _config.Save();
            }
            UpdateVisibilityState();
        }

        private void ToggleVisibility()
        {
            bool nextEnabled;
            lock (_sync)
            {
                nextEnabled = !_config.Enabled;
                _config.Enabled = nextEnabled;
                _config.Save();
            }
            UpdateVisibilityState();
        }

        private void UpdateVisibilityState()
        {
            bool enabled;
            bool hideOnFullscreen;
            lock (_sync)
            {
                enabled = _config.Enabled;
                hideOnFullscreen = _config.HideOnFullscreen;
            }

            bool shouldShow = enabled && !(hideOnFullscreen && _hiddenByFullscreen);
            if (shouldShow)
            {
                if (Visibility != Visibility.Visible)
                {
                    Show();
                    Topmost = _config.Topmost;
                }
            }
            else
            {
                if (Visibility == Visibility.Visible)
                {
                    Hide();
                }
            }
        }

        private void RequestQuit()
        {
            lock (_sync)
            {
                _config.Enabled = false;
                try
                {
                    _config.Save();
                }
                catch
                {
                    // Best effort persist before exiting.
                }
            }
            Cleanup();
            Close();
            if (Application.Current != null)
            {
                Application.Current.Shutdown();
            }
        }

        private bool IsOtherAppFullscreen()
        {
            uint quns;
            if (NativeMethods.SHQueryUserNotificationState(out quns) == 0 && (quns == 3 || quns == 4))
            {
                return true;
            }

            IntPtr fg = NativeMethods.GetForegroundWindow();
            if (fg == IntPtr.Zero || fg == _hwnd)
            {
                return false;
            }

            if (!NativeMethods.IsWindowVisible(fg) || NativeMethods.IsIconic(fg))
            {
                return false;
            }

            StringBuilder classBuf = new StringBuilder(128);
            if (NativeMethods.GetClassName(fg, classBuf, classBuf.Capacity) > 0)
            {
                if (ExemptShellClasses.Contains(classBuf.ToString()))
                {
                    return false;
                }
            }

            uint fgPid;
            NativeMethods.GetWindowThreadProcessId(fg, out fgPid);
            if (fgPid != 0)
            {
                try
                {
                    using (Process proc = Process.GetProcessById((int)fgPid))
                    {
                        if (string.Equals(proc.ProcessName, "Antigravity", StringComparison.OrdinalIgnoreCase))
                        {
                            return false;
                        }
                    }
                }
                catch
                {
                    // Process may have exited or denied query; proceed with rect check.
                }
            }

            NativeMethods.RECT winRect;
            if (!NativeMethods.GetWindowRect(fg, out winRect))
            {
                return false;
            }

            IntPtr hMon = NativeMethods.MonitorFromWindow(fg, NativeMethods.MONITOR_DEFAULTTONEAREST);
            if (hMon == IntPtr.Zero)
            {
                return false;
            }

            NativeMethods.MONITORINFO mi = new NativeMethods.MONITORINFO();
            mi.cbSize = Marshal.SizeOf(typeof(NativeMethods.MONITORINFO));
            if (!NativeMethods.GetMonitorInfo(hMon, ref mi))
            {
                return false;
            }

            return winRect.Left <= mi.rcMonitor.Left &&
                   winRect.Top <= mi.rcMonitor.Top &&
                   winRect.Right >= mi.rcMonitor.Right &&
                   winRect.Bottom >= mi.rcMonitor.Bottom;
        }

        private void OnAnimationTick(object sender, EventArgs e)
        {
            if (_shuttingDown)
            {
                return;
            }

            DateTime now = DateTime.UtcNow;
            double dt = (now - _lastTickUtc).TotalSeconds;
            if (dt <= 0 || dt > 0.25)
            {
                dt = 0.033;
            }
            _lastTickUtc = now;

            // Periodic fullscreen check (~500ms)
            if (now >= _nextFullscreenCheckUtc)
            {
                _nextFullscreenCheckUtc = now.AddMilliseconds(500);
                bool hideFs;
                lock (_sync)
                {
                    hideFs = _config.HideOnFullscreen;
                }
                bool fs = hideFs && IsOtherAppFullscreen();
                if (fs != _hiddenByFullscreen)
                {
                    _hiddenByFullscreen = fs;
                    UpdateVisibilityState();
                }
            }

            // State lifecycle transitions (Ready -> Idle after 12s, Idle -> Sleeping after 90s)
            bool stateAutoChanged = false;
            PetState state;
            string emotion;
            bool autoWalk;
            SpriteStyleMode styleMode;
            lock (_sync)
            {
                if (_state == PetState.Ready && _readyUntilUtc != DateTime.MinValue && now >= _readyUntilUtc)
                {
                    _state = PetState.Idle;
                    _emotion = "calm";
                    _statusLabel = PickRandomQuip(IdleQuips, _statusLabel);
                    _readyUntilUtc = DateTime.MinValue;
                    _stateChangedUtc = now;
                    _lastActivityUtc = now;
                    _lastQuipUtc = now;
                    stateAutoChanged = true;
                }
                else if (_state == PetState.Idle && !_isDragging && (now - _lastActivityUtc).TotalSeconds >= IdleToSleepSeconds)
                {
                    _state = PetState.Sleeping;
                    _emotion = "sleepy";
                    _statusLabel = "Tipsy naptime...";
                    _stateChangedUtc = now;
                    _walkUntilUtc = DateTime.MinValue;
                    stateAutoChanged = true;
                }
                else if (_state == PetState.Idle && !_isDragging &&
                         (now - _lastQuipUtc).TotalSeconds >= 32.0 &&
                         (now - _lastActivityUtc).TotalSeconds >= 20.0)
                {
                    _statusLabel = PickRandomQuip(IdleQuips, _statusLabel);
                    _lastQuipUtc = now;
                    stateAutoChanged = true;
                }

                state = _state;
                emotion = _emotion;
                autoWalk = _config.AutoWalk;
                styleMode = ParseStyleMode(_config.StyleMode);
            }

            if (stateAutoChanged)
            {
                ApplyScaleAndBubble();
            }

            if (Visibility != Visibility.Visible)
            {
                return;
            }

            double t = (now - _stateChangedUtc).TotalSeconds;
            double globalT = now.TimeOfDay.TotalSeconds;

            double scaleX = _walkDirection >= 0 ? 1.0 : -1.0;
            double scaleY = 1.0;
            double tx = 0.0;
            double ty = 0.0;
            double rot = 0.0;

            bool walkingNow = false;
            if (autoWalk && !_isDragging && state == PetState.Idle)
            {
                if (now < _walkUntilUtc)
                {
                    walkingNow = true;
                }
                else if (now >= _nextWalkUtc)
                {
                    _walkDirection = (_rng.Next(2) == 0) ? -1.0 : 1.0;
                    _walkUntilUtc = now.AddSeconds(2.2 + _rng.NextDouble() * 2.6);
                    _nextWalkUtc = _walkUntilUtc.AddSeconds(12.0 + _rng.NextDouble() * 14.0);
                    walkingNow = true;
                }
            }
            else if (now < _walkUntilUtc && !_isDragging && state == PetState.Idle)
            {
                walkingNow = true;
            }

            string currentMood = GetMoodKey(state, walkingNow);
            string currentEmotion = GetEffectiveEmotionKey(state, emotion, walkingNow, styleMode);
            ApplyMoodAndStyle(currentMood, currentEmotion, styleMode, now, false);
            AdvanceAnimationFrames(dt);

            if (walkingNow)
            {
                Rect work = GetCurrentWorkAreaDip();
                double w = ActualWidth > 10 ? ActualWidth : 150.0;
                double minX = work.Left + 8.0;
                double maxX = work.Right - w - 8.0;
                if (maxX > minX)
                {
                    double speed = 44.0 * _config.Scale;
                    double nextLeft = Left + (_walkDirection * speed * dt);
                    if (nextLeft <= minX)
                    {
                        nextLeft = minX;
                        _walkDirection = 1.0;
                    }
                    else if (nextLeft >= maxX)
                    {
                        nextLeft = maxX;
                        _walkDirection = -1.0;
                    }
                    Left = nextLeft;
                    scaleX = _walkDirection >= 0 ? 1.0 : -1.0;
                }
            }

            // Procedural animations per state
            double sparkleLeftOpacity = 0.0;
            double sparkleRightOpacity = 0.0;
            bool showBadge = false;
            string badgeGlyph = string.Empty;
            Color badgeBorder = Color.FromRgb(0xF4, 0x72, 0xB6);
            Color badgeFg = Color.FromRgb(0xFB, 0x71, 0x85);
            double badgeY = 0.0;
            bool showSleep = false;

            switch (state)
            {
                case PetState.Idle:
                    if (walkingNow)
                    {
                        double walkCycle = Math.Abs(Math.Sin(globalT * 9.5));
                        ty = -walkCycle * 6.0;
                        rot = Math.Sin(globalT * 9.5) * 3.5;
                        scaleY = 0.97 + walkCycle * 0.05;
                    }
                    else
                    {
                        double breath = Math.Sin(globalT * 2.4);
                        ty = breath * -2.2;
                        scaleY = 1.0 + breath * 0.022;
                        double pulse = Math.Max(0.0, Math.Sin(globalT * 1.4));
                        sparkleLeftOpacity = pulse * 0.65;
                    }
                    break;

                case PetState.Working:
                    double hop = Math.Abs(Math.Sin(t * 7.2));
                    ty = -hop * 12.0;
                    scaleY = 0.94 + hop * 0.09;
                    rot = Math.Sin(t * 7.2) * 3.0;
                    showBadge = true;
                    badgeGlyph = "\u2726";
                    if (string.Equals(emotion, "thinking", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(emotion, "planning", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(emotion, "verifying", StringComparison.OrdinalIgnoreCase))
                    {
                        badgeBorder = Color.FromRgb(0xFB, 0xBF, 0x24);
                        badgeFg = Color.FromRgb(0xFB, 0xBF, 0x24);
                    }
                    else
                    {
                        badgeBorder = Color.FromRgb(0xF4, 0x72, 0xB6);
                        badgeFg = Color.FromRgb(0xFB, 0x71, 0x85);
                    }
                    badgeY = Math.Sin(t * 5.0) * 3.5;
                    sparkleLeftOpacity = 0.45 + 0.55 * Math.Abs(Math.Sin(t * 4.5));
                    sparkleRightOpacity = 0.45 + 0.55 * Math.Abs(Math.Cos(t * 4.5));
                    break;

                case PetState.Background:
                    double floatY = Math.Sin(t * 2.2);
                    ty = floatY * -5.0;
                    scaleY = 1.0 + floatY * 0.015;
                    showBadge = true;
                    badgeGlyph = "\u263D";
                    badgeBorder = Color.FromRgb(0xC0, 0x84, 0xFC);
                    badgeFg = Color.FromRgb(0xFD, 0xF2, 0xF8);
                    badgeY = Math.Cos(t * 2.2) * 2.5;
                    break;

                case PetState.NeedsInput:
                    double attn = Math.Abs(Math.Sin(t * 4.2));
                    ty = -attn * 7.5;
                    scaleY = 0.97 + attn * 0.05;
                    showBadge = true;
                    badgeGlyph = "!";
                    badgeBorder = Color.FromRgb(0xFB, 0xBF, 0x24);
                    badgeFg = Color.FromRgb(0xFB, 0xBF, 0x24);
                    badgeY = -attn * 4.0;
                    break;

                case PetState.Ready:
                    double cycle = (t * 2.2) % 2.0;
                    double jumpEnv = cycle < 1.3 ? Math.Abs(Math.Sin((cycle / 1.3) * Math.PI * 2.0)) : 0.0;
                    ty = -jumpEnv * 18.0;
                    scaleY = 0.94 + jumpEnv * 0.1;
                    rot = Math.Sin(t * 8.0) * 4.0;
                    showBadge = true;
                    badgeGlyph = "\u2726";
                    badgeBorder = Color.FromRgb(0x34, 0xD3, 0x99);
                    badgeFg = Color.FromRgb(0x34, 0xD3, 0x99);
                    badgeY = Math.Sin(t * 6.0) * 4.0;
                    sparkleLeftOpacity = 0.6 + 0.4 * Math.Sin(t * 9.0);
                    sparkleRightOpacity = 0.6 + 0.4 * Math.Cos(t * 9.0);
                    break;

                case PetState.Blocked:
                    double shakeDecay = Math.Exp(-(t % 1.4) * 3.0);
                    tx = Math.Sin(t * 28.0) * 5.5 * shakeDecay;
                    showBadge = true;
                    badgeGlyph = "!";
                    badgeBorder = Color.FromRgb(0xFB, 0x71, 0x85);
                    badgeFg = Color.FromRgb(0xFB, 0x71, 0x85);
                    badgeY = Math.Sin(t * 8.0) * 1.5;
                    break;

                case PetState.Sleeping:
                    double slowBreath = Math.Sin(t * 1.3);
                    ty = slowBreath * -1.4;
                    scaleY = 1.0 + slowBreath * 0.028;
                    showSleep = true;
                    double zCycle = (t * 0.55) % 1.0;
                    _sleepTranslate.Y = -zCycle * 16.0;
                    _sleepTranslate.X = Math.Sin(t * 1.8) * 3.0;
                    _sleepText.Opacity = Math.Sin(zCycle * Math.PI);
                    break;
            }

            // Manual jump burst overlay
            if (now < _jumpUntilUtc)
            {
                double rem = (_jumpUntilUtc - now).TotalSeconds / 0.75;
                double burst = Math.Abs(Math.Sin(rem * Math.PI * 2.0));
                ty -= burst * 16.0;
                scaleY = 0.94 + burst * 0.1;
                sparkleLeftOpacity = 1.0;
                sparkleRightOpacity = 1.0;
            }

            _spriteScale.ScaleX = scaleX;
            _spriteScale.ScaleY = scaleY;
            _spriteTranslate.X = tx;
            _spriteTranslate.Y = ty;
            _spriteRotate.Angle = rot;

            _sparkleLeft.Opacity = sparkleLeftOpacity;
            _sparkleRight.Opacity = sparkleRightOpacity;

            if (showBadge)
            {
                _badgeContainer.Visibility = Visibility.Visible;
                _badgeText.Text = badgeGlyph;
                _badgeText.Foreground = new SolidColorBrush(badgeFg);
                _badgeContainer.BorderBrush = new SolidColorBrush(badgeBorder);
                _badgeTranslate.Y = badgeY;
            }
            else
            {
                _badgeContainer.Visibility = Visibility.Collapsed;
            }

            _sleepText.Visibility = showSleep ? Visibility.Visible : Visibility.Collapsed;
        }

        private void StartHttpServer()
        {
            try
            {
                _httpListener = new HttpListener();
                _httpListener.Prefixes.Add(string.Format("http://127.0.0.1:{0}/", BridgeFiles.DefaultPort));
                _httpListener.Start();

                _httpThread = new Thread(HttpServerLoop);
                _httpThread.IsBackground = true;
                _httpThread.Name = "FemmePetHttpBridge";
                _httpThread.Start();
            }
            catch
            {
                // If port binding fails, continue running UI cleanly.
                _httpListener = null;
            }
        }

        private void StopHttpServer()
        {
            try
            {
                if (_httpListener != null)
                {
                    _httpListener.Stop();
                    _httpListener.Close();
                    _httpListener = null;
                }
            }
            catch
            {
                // Ignore shutdown race.
            }
        }

        private void HttpServerLoop()
        {
            while (!_shuttingDown && _httpListener != null && _httpListener.IsListening)
            {
                HttpListenerContext ctx;
                try
                {
                    ctx = _httpListener.GetContext();
                }
                catch
                {
                    break;
                }

                if (ctx != null)
                {
                    ThreadPool.QueueUserWorkItem(delegate(object stateObj)
                    {
                        HandleHttpRequest((HttpListenerContext)stateObj);
                    }, ctx);
                }
            }
        }

        private void HandleHttpRequest(HttpListenerContext ctx)
        {
            try
            {
                HttpListenerRequest req = ctx.Request;
                HttpListenerResponse resp = ctx.Response;
                string path = req.Url != null ? req.Url.AbsolutePath : "/";
                string method = req.HttpMethod != null ? req.HttpMethod.ToUpperInvariant() : "GET";

                if (method == "GET" && string.Equals(path, "/health", StringComparison.OrdinalIgnoreCase))
                {
                    HandleHealthRequest(resp);
                    return;
                }

                if (method == "POST" && (string.Equals(path, "/state", StringComparison.OrdinalIgnoreCase) ||
                                         string.Equals(path, "/control", StringComparison.OrdinalIgnoreCase)))
                {
                    string providedToken = req.Headers[BridgeFiles.AuthHeader];
                    if (!ConstantTimeEquals(providedToken, _token))
                    {
                        Dictionary<string, object> unauth = new Dictionary<string, object>();
                        unauth["ok"] = false;
                        unauth["error"] = "unauthorized";
                        WriteJsonResponse(resp, 401, unauth);
                        return;
                    }

                    string body = ReadBodyString(req);
                    if (string.Equals(path, "/state", StringComparison.OrdinalIgnoreCase))
                    {
                        HandleStateRequest(body, resp);
                    }
                    else
                    {
                        HandleControlRequest(body, resp);
                    }
                    return;
                }

                Dictionary<string, object> notFound = new Dictionary<string, object>();
                notFound["ok"] = false;
                notFound["error"] = "not_found";
                WriteJsonResponse(resp, 404, notFound);
            }
            catch
            {
                try
                {
                    ctx.Response.StatusCode = 500;
                    ctx.Response.Close();
                }
                catch
                {
                    // Ignore.
                }
            }
        }

        private void HandleHealthRequest(HttpListenerResponse resp)
        {
            bool visibleSnapshot = false;
            double actualLeft;
            double actualTop;
            lock (_sync)
            {
                actualLeft = _config.Left;
                actualTop = _config.Top;
            }

            if (!_shuttingDown)
            {
                try
                {
                    Dispatcher.Invoke(DispatcherPriority.Normal, new Action(delegate
                    {
                        visibleSnapshot = (Visibility == Visibility.Visible);
                        if (!double.IsNaN(Left) && !double.IsNaN(Top))
                        {
                            actualLeft = Left;
                            actualTop = Top;
                        }
                    }));
                }
                catch
                {
                    // Fallback to config if dispatcher is closing.
                }
            }

            Dictionary<string, object> payload = new Dictionary<string, object>();
            lock (_sync)
            {
                payload["ok"] = true;
                payload["app"] = "FemmePet";
                payload["running"] = true;
                payload["enabled"] = _config.Enabled;
                payload["visible"] = visibleSnapshot;
                payload["state"] = FormatStateWire(_state);
                payload["emotion"] = _emotion;
                payload["label"] = _statusLabel;
                payload["conversationId"] = _conversationId;
                payload["scale"] = _config.Scale;
                payload["styleMode"] = _config.StyleMode;
                payload["activeClip"] = _activeClipIdSnapshot;
                payload["activeClipStyle"] = _activeClipStyleSnapshot;
                payload["activeClipRenderMode"] = _activeClipRenderModeSnapshot;
                payload["clipCount"] = _clips.Count;
                payload["autoWalk"] = _config.AutoWalk;
                payload["hideOnFullscreen"] = _config.HideOnFullscreen;
                payload["topmost"] = _config.Topmost;
                payload["left"] = actualLeft;
                payload["top"] = actualTop;
                payload["hwnd"] = _hwnd.ToInt64();
                payload["completedTasks"] = _completedTasks;
                payload["toolCalls"] = _toolCalls;
            }

            WriteJsonResponse(resp, 200, payload);
        }

        private void HandleStateRequest(string body, HttpListenerResponse resp)
        {
            Dictionary<string, object> data = ParseJsonObject(body);
            string rawState = GetString(data, "state");
            string rawEmotion = GetString(data, "emotion").ToLowerInvariant();
            string label = GetString(data, "label");
            string title = GetString(data, "title");
            string conversationId = GetString(data, "conversationId");
            int taskInc = Math.Max(0, GetInt(data, "taskIncrement"));
            int toolInc = Math.Max(0, GetInt(data, "toolIncrement"));

            PetState mappedState;
            if (!TryMapIncomingState(rawState, out mappedState))
            {
                Dictionary<string, object> bad = new Dictionary<string, object>();
                bad["ok"] = false;
                bad["error"] = "invalid_state";
                WriteJsonResponse(resp, 400, bad);
                return;
            }

            string resolvedEmotion = !string.IsNullOrEmpty(rawEmotion)
                ? rawEmotion
                : DefaultEmotionForState(mappedState);

            string resolvedLabel = !string.IsNullOrEmpty(label)
                ? label
                : (!string.IsNullOrEmpty(title) ? title : DefaultLabelForState(mappedState));

            DateTime now = DateTime.UtcNow;
            lock (_sync)
            {
                _state = mappedState;
                _emotion = resolvedEmotion;
                _statusLabel = resolvedLabel;
                if (!string.IsNullOrEmpty(conversationId))
                {
                    _conversationId = conversationId;
                }
                _completedTasks += taskInc;
                _toolCalls += toolInc;
                _stateChangedUtc = now;
                _lastActivityUtc = now;
                _lastQuipUtc = now;

                if (mappedState == PetState.Ready)
                {
                    _readyUntilUtc = now.AddSeconds(ReadyDurationSeconds);
                }
                else
                {
                    _readyUntilUtc = DateTime.MinValue;
                }

                if (mappedState != PetState.Idle)
                {
                    _walkUntilUtc = DateTime.MinValue;
                }
            }

            if (!_shuttingDown)
            {
                Dispatcher.BeginInvoke(new Action(delegate
                {
                    ApplyScaleAndBubble();
                    RefreshClipForCurrentMood(false);
                }));
            }

            Dictionary<string, object> ok = new Dictionary<string, object>();
            ok["ok"] = true;
            ok["state"] = FormatStateWire(mappedState);
            ok["emotion"] = resolvedEmotion;
            ok["label"] = resolvedLabel;
            WriteJsonResponse(resp, 200, ok);
        }

        private void HandleControlRequest(string body, HttpListenerResponse resp)
        {
            Dictionary<string, object> data = ParseJsonObject(body);
            string action = GetString(data, "action");
            if (string.IsNullOrEmpty(action))
            {
                Dictionary<string, object> bad = new Dictionary<string, object>();
                bad["ok"] = false;
                bad["error"] = "missing_action";
                WriteJsonResponse(resp, 400, bad);
                return;
            }

            string norm = action.Trim().ToLowerInvariant();
            if (norm != "show" && norm != "hide" && norm != "toggle" &&
                norm != "walk" && norm != "jump" && norm != "pat" &&
                norm != "resetpos" && norm != "quit" && norm != "style" &&
                norm != "cyclestyle" && norm != "nextanim")
            {
                Dictionary<string, object> bad = new Dictionary<string, object>();
                bad["ok"] = false;
                bad["error"] = "unknown_action";
                WriteJsonResponse(resp, 400, bad);
                return;
            }

            string actionValue = string.Empty;
            if (norm == "style")
            {
                string rawVal = GetString(data, "value");
                if (!string.Equals(rawVal, "mixed", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(rawVal, "official", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(rawVal, "chibi", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(rawVal, "animated", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(rawVal, "fanart", StringComparison.OrdinalIgnoreCase) &&
                    !string.Equals(rawVal, "full", StringComparison.OrdinalIgnoreCase))
                {
                    Dictionary<string, object> bad = new Dictionary<string, object>();
                    bad["ok"] = false;
                    bad["error"] = "invalid_style";
                    WriteJsonResponse(resp, 400, bad);
                    return;
                }
                actionValue = NormalizeStyleModeString(rawVal);
                lock (_sync)
                {
                    _config.StyleMode = actionValue;
                }
            }

            if (!_shuttingDown)
            {
                Dispatcher.BeginInvoke(new Action(delegate
                {
                    ExecuteControlAction(norm, actionValue);
                }));
            }

            Dictionary<string, object> ok = new Dictionary<string, object>();
            ok["ok"] = true;
            ok["action"] = norm;
            if (norm == "style")
            {
                ok["value"] = actionValue;
            }
            WriteJsonResponse(resp, 200, ok);
        }

        private void ExecuteControlAction(string action, string value)
        {
            switch (action)
            {
                case "show":
                    _hiddenByFullscreen = false;
                    SetUserEnabled(true);
                    break;
                case "hide":
                    SetUserEnabled(false);
                    break;
                case "toggle":
                    ToggleVisibility();
                    break;
                case "walk":
                    TriggerWalkBurst();
                    break;
                case "jump":
                    TriggerJumpBurst();
                    break;
                case "pat":
                    TriggerPatReaction();
                    break;
                case "resetpos":
                    ResetPosition();
                    break;
                case "style":
                    SetStyleMode(value);
                    break;
                case "cyclestyle":
                    CycleStyleMode();
                    break;
                case "nextanim":
                    AdvanceToNextMatchingClip();
                    break;
                case "quit":
                    RequestQuit();
                    break;
            }
        }

        private static bool TryMapIncomingState(string raw, out PetState state)
        {
            state = PetState.Idle;
            if (string.IsNullOrEmpty(raw))
            {
                return false;
            }

            switch (raw.Trim().ToLowerInvariant())
            {
                case "idle":
                    state = PetState.Idle;
                    return true;
                case "running":
                case "working":
                case "thinking":
                    state = PetState.Working;
                    return true;
                case "background_running":
                case "background":
                    state = PetState.Background;
                    return true;
                case "needs_input":
                case "needsinput":
                case "waiting":
                    state = PetState.NeedsInput;
                    return true;
                case "ready":
                    state = PetState.Ready;
                    return true;
                case "blocked":
                case "error":
                    state = PetState.Blocked;
                    return true;
                case "sleeping":
                    state = PetState.Sleeping;
                    return true;
                default:
                    return false;
            }
        }

        private static string FormatStateWire(PetState state)
        {
            switch (state)
            {
                case PetState.Idle:
                    return "idle";
                case PetState.Working:
                    return "running";
                case PetState.Background:
                    return "background_running";
                case PetState.NeedsInput:
                    return "needs_input";
                case PetState.Ready:
                    return "ready";
                case PetState.Blocked:
                    return "blocked";
                case PetState.Sleeping:
                    return "sleeping";
                default:
                    return "idle";
            }
        }

        private static string FormatStateName(PetState state)
        {
            switch (state)
            {
                case PetState.NeedsInput:
                    return "Needs Input";
                default:
                    return state.ToString();
            }
        }

        private string DefaultLabelForState(PetState state)
        {
            switch (state)
            {
                case PetState.Working:
                    return "Brewing up a fix...";
                case PetState.Background:
                    return "Simmering in the back...";
                case PetState.NeedsInput:
                    return "Your call, darling!";
                case PetState.Ready:
                    return PickRandomQuip(ReadyQuips, _statusLabel);
                case PetState.Blocked:
                    return PickRandomQuip(BlockedQuips, _statusLabel);
                case PetState.Sleeping:
                    return "Tipsy naptime...";
                default:
                    return PickRandomQuip(IdleQuips, _statusLabel);
            }
        }

        private static string ReadBodyString(HttpListenerRequest req)
        {
            if (!req.HasEntityBody)
            {
                return string.Empty;
            }
            Encoding enc = req.ContentEncoding ?? Encoding.UTF8;
            using (StreamReader reader = new StreamReader(req.InputStream, enc))
            {
                return reader.ReadToEnd();
            }
        }

        private static Dictionary<string, object> ParseJsonObject(string json)
        {
            if (string.IsNullOrWhiteSpace(json))
            {
                return new Dictionary<string, object>();
            }
            try
            {
                JavaScriptSerializer serializer = new JavaScriptSerializer();
                Dictionary<string, object> dict = serializer.Deserialize<Dictionary<string, object>>(json);
                return dict ?? new Dictionary<string, object>();
            }
            catch
            {
                return new Dictionary<string, object>();
            }
        }

        private static string GetString(Dictionary<string, object> dict, string key)
        {
            object val;
            if (dict != null && dict.TryGetValue(key, out val) && val != null)
            {
                return Convert.ToString(val).Trim();
            }
            return string.Empty;
        }

        private static int GetInt(Dictionary<string, object> dict, string key)
        {
            object val;
            if (dict != null && dict.TryGetValue(key, out val) && val != null)
            {
                int parsed;
                if (int.TryParse(Convert.ToString(val), out parsed))
                {
                    return parsed;
                }
            }
            return 0;
        }

        private static double GetDouble(Dictionary<string, object> dict, string key)
        {
            object val;
            if (dict != null && dict.TryGetValue(key, out val) && val != null)
            {
                double parsed;
                if (double.TryParse(
                    Convert.ToString(val, System.Globalization.CultureInfo.InvariantCulture),
                    System.Globalization.NumberStyles.Float,
                    System.Globalization.CultureInfo.InvariantCulture,
                    out parsed))
                {
                    return parsed;
                }
            }
            return 0.0;
        }

        private static bool ConstantTimeEquals(string a, string b)
        {
            if (string.IsNullOrEmpty(a) || string.IsNullOrEmpty(b))
            {
                return false;
            }
            if (a.Length != b.Length)
            {
                return false;
            }
            int diff = 0;
            for (int i = 0; i < a.Length; i++)
            {
                diff |= a[i] ^ b[i];
            }
            return diff == 0;
        }

        private static void WriteJsonResponse(HttpListenerResponse resp, int statusCode, Dictionary<string, object> payload)
        {
            JavaScriptSerializer serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(payload);
            byte[] bytes = Encoding.UTF8.GetBytes(json);

            resp.StatusCode = statusCode;
            resp.ContentType = "application/json; charset=utf-8";
            resp.ContentLength64 = bytes.Length;
            using (Stream outStream = resp.OutputStream)
            {
                outStream.Write(bytes, 0, bytes.Length);
            }
        }
    }

    public static class Program
    {
        [STAThread]
        public static void Main(string[] args)
        {
            bool createdNew = false;
            Mutex instanceMutex = null;

            try
            {
                instanceMutex = new Mutex(true, "Global\\FemmePetSingleInstance", out createdNew);
            }
            catch (UnauthorizedAccessException)
            {
                instanceMutex = new Mutex(true, "Local\\FemmePetSingleInstance", out createdNew);
            }

            if (!createdNew)
            {
                BridgeFiles.TryNotifyExistingInstanceShow();
                if (instanceMutex != null)
                {
                    instanceMutex.Dispose();
                }
                return;
            }

            try
            {
                PetConfig config = PetConfig.Load();
                Application app = new Application();
                app.ShutdownMode = ShutdownMode.OnExplicitShutdown;

                FemmeWindow window = new FemmeWindow(config);
                app.MainWindow = window;
                if (config.Enabled)
                {
                    window.Show();
                }
                else
                {
                    window.InitializeHeadlessIfDisabled();
                }

                try
                {
                    app.Run();
                }
                finally
                {
                    window.Cleanup();
                }
            }
            finally
            {
                if (instanceMutex != null)
                {
                    try
                    {
                        instanceMutex.ReleaseMutex();
                    }
                    catch
                    {
                        // Ignore if already released.
                    }
                    instanceMutex.Dispose();
                }
            }
        }
    }
}
