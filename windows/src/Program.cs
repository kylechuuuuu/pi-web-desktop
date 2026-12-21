using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Media;
using System.Net;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace PiWebDesktop
{
    static class Program
    {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        static extern int SetCurrentProcessExplicitAppUserModelID(string appID);

        [DllImport("winmm.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool PlaySound(string sound, IntPtr hmod, uint flags);

        static void Log(string msg)
        {
            try
            {
                File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "notify.log"),
                    DateTime.Now.ToString("HH:mm:ss.fff") + " " + msg + "\r\n");
            }
            catch { }
        }

        [STAThread]
        static void Main(string[] args)
        {
            if (args.Length > 0 && args[0] == "--test-sound")
            {
                string wav = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "done.wav");
                bool ok = false;
                try { ok = File.Exists(wav) && PlaySound(wav, IntPtr.Zero, 0x00020000 | 0x0001 | 0x0002); } catch { }
                Log("test-sound done.wav => " + ok + " exists=" + File.Exists(wav));
                Thread.Sleep(2200);
                return;
            }
            SetCurrentProcessExplicitAppUserModelID("Agegr.PiWeb.Desktop");
            bool createdNew;
            using (var mutex = new Mutex(true, "Local\\PiWebDesktopSingleInstance", out createdNew))
            {
                if (!createdNew)
                {
                    // Existing window: ask it to come to front (or simulate an unread badge for testing).
                    string evtName = (args.Length > 0 && args[0] == "--test-badge")
                        ? "Local\\PiWebDesktopTestBadge" : "Local\\PiWebDesktopActivate";
                    try { using (var ev = EventWaitHandle.OpenExisting(evtName)) ev.Set(); } catch { }
                    return;
                }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new MainForm());
            }
        }
    }

    class MainForm : Form
    {
        private const string Url = "http://127.0.0.1:30141/";
        private const string RunningUrl = "http://127.0.0.1:30141/api/agent/running";
        private WebView2 webView;
        private bool fullScreen;
        private string soundPath;
        private bool pollStarted;
        private int unread;
        private ITaskbarList3 taskbar;
        private IntPtr overlayIcon = IntPtr.Zero;
        private Icon baseIcon;
        private Icon badgedIcon;
        private int lastChimeTick;
        private EventWaitHandle activateEvent;
        private EventWaitHandle testBadgeEvent;

        [DllImport("user32.dll")]
        private static extern bool DestroyIcon(IntPtr hIcon);

        [DllImport("winmm.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool PlaySound(string sound, IntPtr hmod, uint flags);

        [ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090")]
        private class TaskbarListClass { }

        [ComImport, Guid("ea1afb91-9e28-4b86-90e9-9e9f8a5eefaf"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface ITaskbarList3
        {
            void HrInit();
            void AddTab(IntPtr hwnd);
            void DeleteTab(IntPtr hwnd);
            void ActivateTab(IntPtr hwnd);
            void SetActiveAlt(IntPtr hwnd);
            void MarkFullscreenWindow(IntPtr hwnd, [MarshalAs(UnmanagedType.Bool)] bool fFullscreen);
            void SetProgressValue(IntPtr hwnd, ulong ullCompleted, ulong ullTotal);
            void SetProgressState(IntPtr hwnd, int tbpFlags);
            void RegisterTab(IntPtr hwndTab, IntPtr hwndMDI);
            void UnregisterTab(IntPtr hwndTab);
            void SetTabOrder(IntPtr hwndTab, IntPtr hwndInsertBefore);
            void SetTabActive(IntPtr hwndTab, IntPtr hwndMDI, uint dwReserved);
            void SetThumbnailTooltip(IntPtr hwnd, [MarshalAs(UnmanagedType.LPWStr)] string pszTip);
            void SetThumbnailClip(IntPtr hwnd, IntPtr prcClip);
            void SetOverlayIcon(IntPtr hwnd, IntPtr hIcon, [MarshalAs(UnmanagedType.LPWStr)] string pszDescription);
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct FLASHWINFO
        {
            public uint cbSize;
            public IntPtr hwnd;
            public uint dwFlags;
            public uint uCount;
            public uint dwTimeout;
        }

        [DllImport("user32.dll")]
        private static extern bool FlashWindowEx(ref FLASHWINFO pwfi);

        private static void Log(string msg)
        {
            try
            {
                File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "notify.log"),
                    DateTime.Now.ToString("HH:mm:ss.fff") + " " + msg + "\r\n");
            }
            catch { }
        }

        public MainForm()
        {
            Text = "Pi Web";
            var wa = Screen.PrimaryScreen.WorkingArea;
            Width = Math.Min(1440, wa.Width);
            Height = Math.Min(920, wa.Height);
            MinimumSize = new Size(900, 600);
            StartPosition = FormStartPosition.Manual;
            Location = new Point(wa.X + (wa.Width - Width) / 2, wa.Y + (wa.Height - Height) / 2);
            BackColor = Color.FromArgb(26, 26, 26);
            try { baseIcon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); Icon = baseIcon; } catch { }

            webView = new WebView2();
            webView.Dock = DockStyle.Fill;
            try { webView.DefaultBackgroundColor = Color.FromArgb(26, 26, 26); } catch { }
            Controls.Add(webView);

            Shown += async (s, e) => { await InitAsync(); };

            activateEvent = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\PiWebDesktopActivate");
            ThreadPool.RegisterWaitForSingleObject(activateEvent,
                (state, timedOut) => { try { BeginInvoke(new Action(ActivateWindow)); } catch { } },
                null, Timeout.Infinite, false);
            testBadgeEvent = new EventWaitHandle(false, EventResetMode.AutoReset, "Local\\PiWebDesktopTestBadge");
            ThreadPool.RegisterWaitForSingleObject(testBadgeEvent,
                (state, timedOut) =>
                {
                    try
                    {
                        BeginInvoke(new Action(() =>
                        {
                            unread += 2;
                            UpdateOverlay();
                            Log("test badge: unread=" + unread);
                        }));
                    }
                    catch { }
                },
                null, Timeout.Infinite, false);
            KeyDown += (s, e) =>
            {
                if (e.KeyCode == Keys.F5) { webView.Reload(); e.Handled = true; }
                else if (e.KeyCode == Keys.F11) { ToggleFullScreen(); e.Handled = true; }
                else if (e.KeyCode == Keys.Escape && fullScreen) { ToggleFullScreen(); e.Handled = true; }
            };
        }

        private void ActivateWindow()
        {
            if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
            Show();
            Activate();
            BringToFront();
            if (unread > 0)
            {
                unread = 0;
                UpdateOverlay();
                Log("badge cleared via activate");
            }
        }

        private void ToggleFullScreen()
        {
            fullScreen = !fullScreen;
            FormBorderStyle = fullScreen ? FormBorderStyle.None : FormBorderStyle.Sizable;
            WindowState = fullScreen ? FormWindowState.Maximized : FormWindowState.Normal;
        }

        private async Task InitAsync()
        {
            try
            {
                await EnsureServerAsync();

                string userData = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "PiWebDesktop", "WebView2");
                Directory.CreateDirectory(userData);

                var options = new CoreWebView2EnvironmentOptions("--autoplay-policy=no-user-gesture-required");
                var env = await CoreWebView2Environment.CreateAsync(null, userData, options);
                await webView.EnsureCoreWebView2Async(env);

                webView.CoreWebView2.NewWindowRequested += OnNewWindowRequested;
                webView.CoreWebView2.Settings.IsStatusBarEnabled = false;
                // The wrapper plays its own chime; mute pi-web's built-in sound to avoid double chimes.
                try
                {
                    await webView.CoreWebView2.AddScriptToExecuteOnDocumentCreatedAsync(
                        "try{localStorage.setItem('pi-sound-enabled','false');}catch(e){}");
                }
                catch { }
                webView.Source = new Uri(Url);

                if (!pollStarted)
                {
                    pollStarted = true;
                    soundPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "done.wav");
                    try { taskbar = (ITaskbarList3)new TaskbarListClass(); taskbar.HrInit(); }
                    catch (Exception ex) { taskbar = null; Log("taskbar init error: " + ex.Message); }
                    StartCompletionWatcher();
                }
            }
            catch (Exception ex)
            {
                MessageBox.Show("Pi Web 窗口初始化失败：" + ex.Message, "Pi Web",
                    MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        private void OnNewWindowRequested(object sender, CoreWebView2NewWindowRequestedEventArgs e)
        {
            if (e.Uri != null &&
                (e.Uri.StartsWith("http://127.0.0.1:30141", StringComparison.OrdinalIgnoreCase) ||
                 e.Uri.StartsWith("http://localhost:30141", StringComparison.OrdinalIgnoreCase)))
            {
                return; // keep Pi Web's own popups inside the app
            }
            e.Handled = true;
            try { Process.Start(new ProcessStartInfo(e.Uri) { UseShellExecute = true }); } catch { }
        }

        private void StartCompletionWatcher()
        {
            var t = new Thread(() =>
            {
                System.Collections.Generic.HashSet<string> prev = null;
                while (!IsDisposed)
                {
                    Thread.Sleep(1200);
                    try
                    {
                        var now = GetRunningIds();
                        if (now == null) continue; // server busy/unreachable
                        if (prev != null)
                        {
                            bool finished = false;
                            foreach (var id in prev)
                            {
                                if (!now.Contains(id)) { finished = true; break; }
                            }
                            if (finished) { Log("finished: prev=[" + string.Join(",", new System.Collections.Generic.List<string>(prev).ToArray()) + "] now=[" + string.Join(",", new System.Collections.Generic.List<string>(now).ToArray()) + "]"); NotifyDone(); }
                        }
                        else Log("init running=[" + string.Join(",", new System.Collections.Generic.List<string>(now).ToArray()) + "]");
                        prev = now;
                    }
                    catch (Exception ex) { Log("poll error: " + ex.Message); }
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private static System.Collections.Generic.HashSet<string> GetRunningIds()
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(RunningUrl);
                req.Timeout = 3000;
                req.ReadWriteTimeout = 3000;
                req.Proxy = null;
                using (var resp = req.GetResponse())
                using (var reader = new StreamReader(resp.GetResponseStream()))
                {
                    string body = reader.ReadToEnd();
                    var m = Regex.Match(body, "\"runningSessionIds\"\\s*:\\s*\\[([^\\]]*)\\]");
                    if (!m.Success) return null;
                    var set = new System.Collections.Generic.HashSet<string>();
                    foreach (Match id in Regex.Matches(m.Groups[1].Value, "\"([^\"]+)\""))
                    {
                        set.Add(id.Groups[1].Value);
                    }
                    return set;
                }
            }
            catch { return null; }
        }

        protected override void OnActivated(EventArgs e)
        {
            base.OnActivated(e);
            if (unread > 0 || Text != "Pi Web")
            {
                unread = 0;
                UpdateOverlay();
                Log("window activated: unread cleared");
            }
        }

        private void UpdateOverlay()
        {
            // Windows 11 does not refresh the taskbar button icon on WM_SETICON, and
            // SetOverlayIcon fails on this machine (0x8007007E). Use the taskbar progress
            // state (TBPF_ERROR = red indicator bar on the taskbar button) + count in the title.
            try
            {
                if (taskbar != null)
                {
                    try { taskbar.SetProgressState(Handle, unread > 0 ? 4 : 0); Log("SetProgressState ok"); }
                    catch (Exception ex) { Log("SetProgressState err: " + ex.Message); }
                    if (unread > 0)
                    {
                        try { taskbar.SetProgressValue(Handle, 1, 1); Log("SetProgressValue ok"); }
                        catch (Exception ex) { Log("SetProgressValue err: " + ex.Message); }
                    }
                }
                Text = unread > 0 ? "(" + unread + ") Pi Web" : "Pi Web";
                Log("badge update: unread=" + unread);
            }
            catch (Exception ex) { Log("badge error: " + ex.Message); }
        }

        private void NotifyDone()
        {
            try
            {
                if (InvokeRequired) { BeginInvoke(new Action(NotifyDone)); return; }

                // Play the custom chime through the Windows audio pipeline (winmm PlaySound).
                // It uses the default output device, so it follows the global system volume
                // and mute just like ordinary app audio. If done.wav is missing, fall back to
                // the Windows system notification sound.
                // Cooldown so several sessions finishing together produce one chime.
                int nowTick = Environment.TickCount;
                if (unchecked(nowTick - lastChimeTick) > 2500)
                {
                    lastChimeTick = nowTick;
                    try
                    {
                        bool played = soundPath != null && File.Exists(soundPath)
                            && PlaySound(soundPath, IntPtr.Zero, 0x00020000 | 0x0001 | 0x0002);
                        if (played) Log("chime played (done.wav)");
                        else
                        {
                            SystemSounds.Asterisk.Play();
                            Log("chime played (system fallback)");
                        }
                    }
                    catch (Exception ex) { Log("chime error: " + ex.Message); }
                }
                else Log("chime skipped (cooldown)");

                bool active = (Form.ActiveForm == this);
                if (!active)
                {
                    unread++;
                    UpdateOverlay();
                    Log("unread=" + unread + " (window not foreground)");
                    var info = new FLASHWINFO();
                    info.cbSize = (uint)Marshal.SizeOf(typeof(FLASHWINFO));
                    info.hwnd = Handle;
                    info.dwFlags = 0x00000003 | 0x0000000C; // FLASHW_ALL | FLASHW_TIMERNOFG
                    info.uCount = 5;
                    info.dwTimeout = 0;
                    FlashWindowEx(ref info);
                }
            }
            catch (Exception ex) { Log("notify error: " + ex.Message); }
        }

        private static bool IsServerUp()
        {
            try
            {
                var req = (HttpWebRequest)WebRequest.Create(Url);
                req.Timeout = 1000;
                req.ReadWriteTimeout = 1000;
                req.Proxy = null;
                using (var resp = req.GetResponse()) { return true; }
            }
            catch { return false; }
        }

        private static string FindRoot()
        {
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            if (File.Exists(Path.Combine(baseDir, "payload", "node", "node.exe"))) return baseDir;
            string parent = Path.GetFullPath(Path.Combine(baseDir, ".."));
            if (File.Exists(Path.Combine(parent, "payload", "node", "node.exe"))) return parent;
            return null;
        }

        private static async Task EnsureServerAsync()
        {
            if (IsServerUp()) return;

            string root = FindRoot();
            if (root == null) return;

            string node = Path.Combine(root, "payload", "node", "node.exe");
            string entry = Path.Combine(root, "payload", "app", "node_modules", "@agegr", "pi-web", "bin", "pi-web.js");
            if (!File.Exists(node) || !File.Exists(entry)) return;

            var psi = new ProcessStartInfo(node, "\"" + entry + "\" --no-open");
            psi.WorkingDirectory = Path.Combine(root, "payload", "app");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.EnvironmentVariables["PI_WEB_NO_OPEN"] = "1";
            try { Process.Start(psi); } catch { return; }

            for (int i = 0; i < 80; i++)
            {
                if (IsServerUp()) return;
                await Task.Delay(250);
            }
        }
    }
}
