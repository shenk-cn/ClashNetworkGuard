using System;
using System.Diagnostics;
using System.IO;
using System.ServiceProcess;

namespace ClashNetworkGuard
{
    public sealed class GuardService : ServiceBase
    {
        public GuardService()
        {
            ServiceName = "ClashNetworkGuard";
            CanStop = true;
            CanShutdown = true;
            AutoLog = false;
        }

        protected override void OnStart(string[] args)
        {
        }

        protected override void OnStop()
        {
            // Deliberately do not run network cleanup during upgrade/uninstall.
        }

        protected override void OnShutdown()
        {
            RunMinimalShutdown();
            base.OnShutdown();
        }

        private void RunMinimalShutdown()
        {
            try
            {
                try
                {
                    RequestAdditionalTime(10000);
                }
                catch
                {
                }

                string baseDirectory = AppDomain.CurrentDomain.BaseDirectory;
                string scriptPath = Path.Combine(
                    baseDirectory,
                    "ClashNetworkGuard-MinimalShutdown.ps1"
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
                        "-File \"" + scriptPath + "\" -Reason Shutdown",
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

                    if (!process.WaitForExit(8000))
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

        public static void Main()
        {
            ServiceBase.Run(new GuardService());
        }
    }
}
