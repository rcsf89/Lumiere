// Inert QA fixture only. No UI, external calls, real application or installer.
using System;
using System.IO;
using System.Threading;
class PackageProbeProcessFixture {
    static int Main(string[] args) {
        if (args.Length != 1 || args[0] != "--qa-self-test") return 64;
        switch (File.ReadAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "fixture-mode.txt"))) {
            case "exit": return 7;
            case "hang": Thread.Sleep(15000); return 0;
            case "silent": return 0;
            case "noisy": Console.Write(new String('x', 4097)); return 0;
            default: Console.Write("fixture"); return 0;
        }
    }
}
