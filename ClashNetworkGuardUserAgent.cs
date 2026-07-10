using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace ClashNetworkGuard
{
    internal sealed class ShutdownWindow : NativeWindow, IDisposable
    {
        private const int WM_QUERYENDSESSION = 0x0011;
        private const int WM_ENDSESSION = 0x0016;
        private int cleanupStarted;

        public ShutdownWindow()
        {
            CreateHandle(new CreateParams
            {
                Caption = "ClashNetworkGuardUserAgent",
                X = -32000,
                Y = -32000,
                Width = 1,
                Height = 1
            });
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_QUERYENDSESSION)
            {
                RunCleanupOnce();
                m.Result = new IntPtr(1);
                return;
            }

            if (m.Msg == WM_ENDSESSION && m.WParam != IntPtr.Zero)
            {
                RunCleanupOnce();
            }

            base.WndProc(ref m);
        }

        public void RunCleanupOnce()
        {
            if (Interlocked.Exchange(ref cleanupStarted, 1) != 0)
            {
                return;
            }

            try
            {
                string baseDirectory = AppDomain.CurrentDomain.BaseDirectory;
                string scriptPath = Path.Combine(
                    baseDirectory,
                    "ClashNetworkGuard-UserCleanup.ps1"
                );

                if (!File.Exists(scriptPath))
                {
                    return;
                }

                string powershell = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.System),
                    "WindowsPowerShell",
                    "v1.0",
                    "powershell.exe"
                );

                var startInfo = new ProcessStartInfo
                {
                    FileName = powershell,
                    Arguments =
                        "-NoProfile -NonInteractive -ExecutionPolicy Bypass " +
                        "-File \"" + scriptPath + "\" -Reason SessionEnding",
                    WorkingDirectory = baseDirectory,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    WindowStyle = ProcessWindowStyle.Hidden
                };

                using (Process process = Process.Start(startInfo))
                {
                    if (process == null)
                    {
                        return;
                    }

                    if (!process.WaitForExit(9000))
                    {
                        try
                        {
                            process.Kill();
                        }
                        catch
                        {
                        }
                    }
                }
            }
            catch
            {
            }
        }

        public void Dispose()
        {
            DestroyHandle();
        }
    }

    internal sealed class AgentContext : ApplicationContext
    {
        private readonly ShutdownWindow window;

        public AgentContext()
        {
            window = new ShutdownWindow();
            Microsoft.Win32.SystemEvents.SessionEnding += OnSessionEnding;
        }

        private void OnSessionEnding(
            object sender,
            Microsoft.Win32.SessionEndingEventArgs e
        )
        {
            window.RunCleanupOnce();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                Microsoft.Win32.SystemEvents.SessionEnding -= OnSessionEnding;
                window.Dispose();
            }

            base.Dispose(disposing);
        }
    }

    internal static class Program
    {
        [DllImport("kernel32.dll")]
        private static extern bool SetProcessShutdownParameters(
            uint dwLevel,
            uint dwFlags
        );

        [STAThread]
        private static void Main()
        {
            try
            {
                SetProcessShutdownParameters(0x3FF, 0);
            }
            catch
            {
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new AgentContext());
        }
    }
}
