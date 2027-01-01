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
}
