import Testing
@testable import LumiereWindows

struct ForegroundLaunchTests {
    @Test func launcherRequiresExactInstallation() {
        let target = #"C:\Programs\Opera\launcher.exe"#
        for image in [#"c:\programs\Opera\opera.exe"#, #"C:\Programs\Opera\120.0.1.2\opera.exe"#] {
            #expect(WindowsApplicationController.matchesTarget(target, image: image))
        }
        for image in [#"D:\Programs\Opera\opera.exe"#, #"C:\Programs\Opera\other\opera.exe"#,
                      #"C:\Programs\Opera\..\opera.exe"#, #"C:\Programs\Opera\opera.exe.bak"#,
                      #"C:\Programs\Opera GX\opera.exe"#] {
            #expect(!WindowsApplicationController.matchesTarget(target, image: image))
        }
    }

    @Test func packagedNotepadRequiresKernelAppIdentityAndSystemLauncher() {
        let system = #"C:\Windows\System32"#
        let target = system + #"\notepad.exe"#
        let image = #"C:\Program Files\WindowsApps\Microsoft.WindowsNotepad_11.2312.18.0_x64__8wekyb3d8bbwe\Notepad\Notepad.exe"#
        let aumid = "Microsoft.WindowsNotepad_8wekyb3d8bbwe!App"
        #expect(WindowsApplicationController.matchesTarget(target, image: image,
            systemDirectory: system, applicationUserModelID: aumid))
        #expect(WindowsApplicationController.matchesTarget(target, image: target))
        #expect(!WindowsApplicationController.matchesTarget(target, image: image,
            systemDirectory: system))
        #expect(!WindowsApplicationController.matchesTarget(target, image: image,
            systemDirectory: system, applicationUserModelID: "Other.Package!App"))
        #expect(!WindowsApplicationController.matchesTarget(#"C:\Users\user\notepad.exe"#, image: image,
            systemDirectory: system, applicationUserModelID: aumid))
        #expect(!WindowsApplicationController.matchesTarget(target, image: #"C:\Other\Notepad.exe.bak"#,
            systemDirectory: system, applicationUserModelID: aumid))
        #expect(!WindowsApplicationController.matchesTarget(target, image: #"C:\Other\..\notepad.exe"#,
            systemDirectory: system, applicationUserModelID: aumid))
    }
}
