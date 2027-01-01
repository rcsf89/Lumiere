import Foundation
import Testing
import LumiereCore
import LumiereRuntime
@testable import LumiereWindows

@Suite("WindowsApplicationController name validation")
struct WindowsApplicationNameTests {
    @Test("plain display names are accepted")
    func acceptsPlainNames() {
        #expect(WindowsApplicationController.isPlainApplicationName("Notepad"))
        #expect(WindowsApplicationController.isPlainApplicationName("Visual Studio Code"))
    }

    @Test("quotes, separators, metacharacters and control chars are rejected")
    func rejectsUnsafeNames() {
        let rejected = [
            "a\"b", "a/b", "a\\b", "a|b", "a&b", "a;b", "a%b", "a^b", "a<b", "a>b", "a`b",
            "a\nb", "a\rb", "a\0b", "", "   ",
        ]
        for name in rejected {
            #expect(!WindowsApplicationController.isPlainApplicationName(name), "expected rejection: \(name.debugDescription)")
        }
        #expect(!WindowsApplicationController.isPlainApplicationName(String(repeating: "a", count: 257)))
    }
}

@Suite("WindowsApplicationController URL opening")
struct WindowsApplicationURLOpenTests {
    @Test("non-browser schemes are rejected before any launch")
    func rejectsUnsafeSchemes() async {
        let controller = WindowsApplicationController()
        for raw in ["file:///C:/Windows/win.ini", "ms-msdt:id", "javascript:alert(1)"] {
            let url = URL(string: raw)!
            do {
                try await controller.open(url: url)
                Issue.record("expected invalidInput for \(raw)")
            } catch let error as LumiereError {
                guard case .invalidInput = error else {
                    Issue.record("expected invalidInput for \(raw), got \(error)")
                    continue
                }
            } catch {
                Issue.record("expected LumiereError for \(raw), got \(error)")
            }
        }
    }
}

@Suite("WindowsApplicationController installed applications")
struct WindowsInstalledApplicationsTests {
    @Test("catalog is non-empty with unique paths and resolves system apps")
    func installedApplications() {
        let controller = WindowsApplicationController()
        let apps = controller.installedApplications()
        #expect(!apps.isEmpty)
        #expect(Set(apps.map(\.path)).count == apps.count)

        let catalog = InstalledAppsCatalog(initialApps: apps, aliases: WindowsApplicationController.catalogAliases)
        let windir = ProcessInfo.processInfo.environment["WINDIR"] ?? "C:\\Windows"
        let system32 = windir + "\\System32"
        if FileManager.default.fileExists(atPath: system32 + "\\notepad.exe") {
            #expect(catalog.resolve(name: "notepad") != nil || catalog.resolve(name: "bloco de notas") != nil)
        }
        if FileManager.default.fileExists(atPath: system32 + "\\calc.exe") {
            #expect(catalog.resolve(name: "calculator") != nil)
            #expect(catalog.resolve(name: "calculadora") != nil)
        }
    }
}

@Suite("Windows Office names do not describe documents")
struct WindowsOfficeAliasTests {
    private typealias Resolved = WindowsApplicationController.ResolvedApplication

    private static let entries: [String: Resolved] = [
        "winword.exe": Resolved(path: #"C:\Office\WINWORD.EXE"#, displayName: "WINWORD", isShortcut: false),
        "word": Resolved(path: #"C:\Office\WINWORD.EXE"#, displayName: "Word", isShortcut: false),
        "excel.exe": Resolved(path: #"C:\Office\EXCEL.EXE"#, displayName: "EXCEL", isShortcut: false),
        "powerpnt.exe": Resolved(path: #"C:\Office\POWERPNT.EXE"#, displayName: "POWERPNT", isShortcut: false),
        "onenote.exe": Resolved(path: #"C:\Office\ONENOTE.EXE"#, displayName: "ONENOTE", isShortcut: false),
    ]

    @Test(arguments: [
        ("abre o Word", "Word"), ("abre o Microsoft Excel", "Excel"),
        ("abre o PowerPoint", "PowerPoint"), ("open Microsoft OneNote", "OneNote"),
    ])
    func opensTheInstalledApp(_ spoken: String, _ expected: String) {
        #expect(Self.actions(for: spoken) == [.openApplication(name: expected)])
    }

    @Test(arguments: ["abre o excel de vendas de julho", "open the word document on the desktop"])
    func longerDocumentRequestsAreNotAppAliases(_ spoken: String) {
        #expect(Self.actions(for: spoken).isEmpty)
    }

    @Test func registeredExecutableRequiredAndAmbiguityRejected() {
        let document = Resolved(path: #"C:\Links\Word.lnk"#, displayName: "Word", isShortcut: true)
        let renamed = Resolved(path: #"C:\Links\other.exe"#, displayName: "Microsoft Word", isShortcut: false)
        let impostors = ["word": document, "microsoft word": renamed]
        #expect(WindowsApplicationController.installedApplications(in: impostors).isEmpty)
        #expect(WindowsApplicationController.officeExecutable(stem: "winword", in: impostors) == nil)
        #expect(WindowsApplicationController.officeStem(for: "Microsoft Word") == "winword")
        #expect(WindowsApplicationController.officeStem(for: "Word.docx") == nil)
        #expect(WindowsApplicationController.officeExecutable(stem: "winword", in: Self.entries)?.displayName == "Word")
        var ambiguous = Self.entries
        ambiguous["other"] = Resolved(path: #"D:\Office\WINWORD.EXE"#, displayName: "Word", isShortcut: false)
        #expect(WindowsApplicationController.officeExecutable(stem: "winword", in: ambiguous) == nil)
    }

    @Test func humanReadableLabelWinsForSameExecutable() {
        let path = #"C:\Example\ex1.exe"#
        let entries = [
            "ex1": Resolved(path: path, displayName: "ex1", isShortcut: false),
            "example": Resolved(path: path, displayName: "Exemplo", isShortcut: false),
        ]
        let apps = WindowsApplicationController.installedApplications(in: entries)
        #expect(apps.map(\.displayName) == ["Exemplo"])
        #expect(apps.first?.alternateNames.contains("ex1") == true)
        #expect(WindowsApplicationController.resolveCatalogApplication("Exemplo", in: entries)?.path == path)
    }

    @Test func windowsNamesResolveInTheRouterAndExecutorAfterRefresh() {
        let calc = Resolved(path: #"C:\Windows\System32\calc.exe"#, displayName: "Calculator", isShortcut: false)
        let tasks = Resolved(path: #"C:\Windows\System32\taskmgr.exe"#, displayName: "Task Manager", isShortcut: false)
        let fixture = ["calc.exe": calc, "taskmgr.exe": tasks]
        let apps = WindowsApplicationController.installedApplications(in: fixture)
        let catalog = InstalledAppsCatalog(initialApps: [], aliases: WindowsApplicationController.catalogAliases)
        catalog.replaceApps(apps)
        for (spoken, expected) in [("calculadora", calc.path), ("Gestor de Tarefas", tasks.path)] {
            let match = catalog.resolveApplication(named: spoken)
            #expect(match != nil)
            if let match {
                #expect(WindowsApplicationController.resolveCatalogApplication(match.displayName, in: fixture)?.path == expected)
            }
        }
        #expect(WindowsApplicationController.resolveCatalogApplication("Task Manager document", in: fixture) == nil)
        let duplicate = Resolved(path: #"D:\Windows\System32\taskmgr.exe"#, displayName: "Task Manager", isShortcut: false)
        var ambiguous = fixture
        ambiguous["other"] = duplicate
        #expect(WindowsApplicationController.resolveCatalogApplication("Task Manager", in: ambiguous) == nil)
    }

    private static func actions(for text: String) -> [Action] {
        let apps = WindowsApplicationController.installedApplications(in: entries)
        let catalog = InstalledAppsCatalog(initialApps: apps, aliases: WindowsApplicationController.catalogAliases)
        let said = Transcript(id: UUID(), text: text, isFinal: true, locale: "pt-PT", startedAt: .now, updatedAt: .now,
                              providerID: FastPathEngine.typedProviderID)
        return FastPathEngine(config: .default, appResolver: catalog)
            .evaluate(transcript: said, sessionOpen: true, snapshot: nil, lastActionLine: nil).actions
    }
}

@Suite("Windows Opera exact browser name")
struct WindowsOperaBrowserAliasTests {
    @Test func explicitInstalledBrowserNameRoutesLocally() {
        let path = #"C:\Users\user\AppData\Local\Programs\Opera\opera.exe"#
        let opera = WindowsApplicationController.ResolvedApplication(path: path, displayName: "Opera", isShortcut: false)
        let fixture = ["opera.exe": opera]
        let apps = WindowsApplicationController.installedApplications(in: fixture)
        let catalog = InstalledAppsCatalog(initialApps: apps, aliases: WindowsApplicationController.catalogAliases)
        #expect(catalog.resolveExactApplication(named: "Navegador Opera")?.displayName == "Opera")
        #expect(WindowsApplicationController.resolveCatalogApplication("Navegador Opera", in: fixture)?.path == path)
        #expect(WindowsApplicationController.resolveCatalogApplication("Navegador Opera", in: [:]) == nil)
        #expect(WindowsApplicationController.resolveCatalogApplication("Navegador Opera GX", in: fixture) == nil)
        let heard = Transcript(id: UUID(), text: "Abre o navegador Opera. Por favor.", isFinal: true, locale: "pt-PT",
            startedAt: .now, updatedAt: .now, providerID: FastPathEngine.typedProviderID)
        let decision = FastPathEngine(config: .default, appResolver: catalog)
            .evaluate(transcript: heard, sessionOpen: true, snapshot: nil, lastActionLine: nil)
        #expect(decision.actions == [.openApplication(name: "Opera")])
    }
}
