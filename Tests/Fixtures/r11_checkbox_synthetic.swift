// Stand-in for the scoped ActionExecutor helper; no Windows or real I/O.
import Foundation
public struct ScreenElement: Sendable {
    enum Role: Sendable { case checkbox, other, row, cell, tab, radio, textField, textArea }
    let id: String; let role: Role
    var value: String? = nil
    var rawRole = "AXTextField"
    var subrole: String? = nil
}
enum WrittenFieldReading {
    static func isSecure(rawRole:String?,subrole:String?) -> Bool {rawRole=="AXSecureTextField" || subrole=="AXSecureTextField"}
    static func isMasked(_ value:String?) -> Bool {value=="***"}
}
enum ObservationValuePolicy {
    static func isSecureSingleElement(_ field:ScreenElement) -> Bool {field.subrole=="AXSecureTextField"}
}
enum ControlCharacterPolicy {
    static func containsForbidden(_ value:String) -> Bool {value.utf16.contains(0)}
}
enum TextInsertionError: Error, Equatable {case inputRefused,effectUnconfirmed}
public struct WindowCaptureIdentity: Sendable { let token: Int }
public protocol AccessibilityReader: Sendable {
    func perform(_ action: String, on element: String) async throws
}
struct Evidence: Sendable { let identity: WindowCaptureIdentity }
enum ActionWindowContext {
    @TaskLocal static var current: Evidence?
}
enum TargetResolutionError: Error, Equatable { case actionNotSent(String, action: String), actionUnconfirmed(String, action: String) }
enum AccessibilityActionError: Error, Equatable { case notSent, unconfirmed }
enum InputDispatchRefusal: Error { case changed }
enum FakeFailure: Error, Equatable { case refused, ambiguous, unsupported }
actor StepMetadataTracker {
    var already = false, applied = false
    func markGoalAlreadySatisfied() { already = true }
    func markEffectApplied() { applied = true }
}
actor SelectionReader: WindowBoundSelectionReader {
    let before: BoundSelectionReading, after: BoundSelectionReading, mutationError: FakeFailure?
    var reads = 0, sends = 0, confirmations = 0
    let identityMatches: Bool
    init(_ before: BoundSelectionReading, _ after: BoundSelectionReading, _ error: FakeFailure? = nil,
         identityMatches: Bool = true) {
        self.before=before;self.after=after;self.mutationError=error;self.identityMatches=identityMatches
    }
    func perform(_ action: String, on element: String) async throws { fatalError("no generic action") }
    func selectionState(_ item: ScreenElement, within window: WindowCaptureIdentity) async throws -> BoundSelectionReading {
        precondition(window.token==7 && item.id=="test")
        reads += 1;return reads==1 ? before:after
    }
    func confirmBoundSelectedItem(_ item: ScreenElement, within window: WindowCaptureIdentity, expected: BoundSelectionState) async throws -> Bool {
        precondition(window.token==7 && item.id=="test" && expected.selected)
        confirmations += 1
        if mutationError != nil { throw FakeFailure.unsupported }
        return identityMatches && after == .known(expected)
    }
    func selectBoundItem(_ item: ScreenElement, within window: WindowCaptureIdentity, expected: BoundSelectionState) async throws {
        precondition(window.token==7 && item.id=="test" && !expected.selected)
        sends += 1
        switch mutationError {
        case .refused: throw AccessibilityActionError.notSent
        case .ambiguous: throw AccessibilityActionError.unconfirmed
        case .unsupported: throw FakeFailure.unsupported
        case nil: break
        }
    }
}

actor Reader: WindowBoundCheckboxReader {
    let before: BoundCheckboxState?, after: BoundCheckboxState?, mutationError: FakeFailure?
    var reads = 0, dispatches = 0, generic = 0, proofs = 0
    let identityMatches: Bool
    init(_ before: BoundCheckboxState?, _ after: BoundCheckboxState?, mutationError: FakeFailure? = nil,
         identityMatches: Bool = true) {
        self.before=before; self.after=after;self.mutationError=mutationError;self.identityMatches=identityMatches
    }
    func perform(_ action: String, on element: String) async throws { generic += 1 }
    func checkboxState(_ element: ScreenElement, within window: WindowCaptureIdentity) async throws -> BoundCheckboxState? {
        precondition(window.token == 7 && element.id == "test")
        reads += 1; precondition(reads == 1); return before
    }
    func confirmBoundCheckboxEffect(_ element: ScreenElement, within window: WindowCaptureIdentity,
                                     before original: BoundCheckboxState) async throws -> Bool {
        precondition(window.token == 7 && element.id == "test" && original == before && dispatches == 1)
        proofs += 1
        return identityMatches && after?.handleGeneration == original.handleGeneration && after?.isOn == !original.isOn
    }
    func toggleCheckbox(_ element: ScreenElement, within window: WindowCaptureIdentity, expected: BoundCheckboxState) async throws {
        precondition(expected == before && window.token == 7 && element.id == "test")
        dispatches += 1
        switch mutationError {
        case .refused: throw AccessibilityActionError.notSent
        case .ambiguous: throw AccessibilityActionError.unconfirmed
        case .unsupported: throw FakeFailure.unsupported
        case nil: break
        }
    }
}
actor WholeValueReader: WindowBoundWholeValueReader {
    let before, after: BoundWholeValueComparison?
    let mutationError: FakeFailure?
    var reads=0, sends=0, confirmations=0
    let identityMatches: Bool
    init(_ before:BoundWholeValueComparison?,_ after:BoundWholeValueComparison?,_ failure:FakeFailure?=nil,
         identityMatches:Bool=true) {
        self.before=before;self.after=after;mutationError=failure;self.identityMatches=identityMatches
    }
    func perform(_ action:String,on element:String) async throws {fatalError("no generic action")}
    func compareWholeValue(_ expected:String,of field:ScreenElement,within window:WindowCaptureIdentity) async throws -> BoundWholeValueComparison? {
        precondition(window.token==7 && field.id=="test")
        reads += 1;precondition(reads==1);return before
    }
    func confirmBoundWholeValueAlreadySatisfied(_ value:String,of field:ScreenElement,within window:WindowCaptureIdentity,expected:BoundWholeValueComparison) async throws -> Bool {
        precondition(window.token==7 && field.id=="test" && expected.matchesExpected)
        confirmations += 1
        if mutationError != nil { throw FakeFailure.unsupported }
        return after == expected
    }
    func confirmBoundWholeValueEffect(_ value:String,of field:ScreenElement,within window:WindowCaptureIdentity,expected:BoundWholeValueComparison) async throws -> Bool {
        precondition(window.token==7 && field.id=="test" && expected.matchesExpected)
        precondition(field.value?.utf16.elementsEqual(value.utf16)==false && sends==1)
        confirmations += 1
        return identityMatches && after == expected
    }
    func replaceBoundWholeValue(_ value:String,before:String,of field:ScreenElement,within window:WindowCaptureIdentity,expected:BoundWholeValueComparison) async throws {
        precondition(window.token==7 && expected.matchesExpected && !value.utf16.elementsEqual(before.utf16))
        sends += 1
        switch mutationError {
        case .refused: throw TextInsertionError.inputRefused
        case .ambiguous: throw TextInsertionError.effectUnconfirmed
        case .unsupported: throw FakeFailure.unsupported
        case nil: break
        }
    }
}
@main struct Checks {
    static func main() async {
        let off = BoundCheckboxState(isOn: false, handleGeneration: 1)
        let on = BoundCheckboxState(isOn: true, handleGeneration: 1)
        let zero = BoundCheckboxState(isOn: false, handleGeneration: 0)
        let replacement = BoundCheckboxState(isOn: true, handleGeneration: 2)
        let element = ScreenElement(id:"test",role:.checkbox), scope = Evidence(identity:.init(token:7))
        let cases: [(BoundCheckboxState?, BoundCheckboxState?, FakeFailure?, Bool, Int, Int)] = [
            (off,on,nil,true,1,1), (on,off,nil,true,1,1),
            (nil,on,nil,false,0,0), (zero,on,nil,false,0,0),
            (off,on,.refused,false,0,1), (off,on,.ambiguous,false,0,1), (off,on,.unsupported,false,0,1),
            (off,nil,nil,false,1,1), (off,off,nil,false,1,1), (off,replacement,nil,false,1,1)
        ]
        for (before,after,expectedError,success,proofs,dispatches) in cases {
            for action in ["AXPress","AXToggle"] {
                let reader=Reader(before,after,mutationError:expectedError), harness=Harness(accessibility:reader)
                var completed=false
                do {try await ActionWindowContext.$current.withValue(scope) {try await harness.go(action,on:element)};completed=true}
                catch {
                    if dispatches==0 || expectedError == .refused {
                        precondition(error as? TargetResolutionError == .actionNotSent("test",action:"AXToggle"))
                    } else {precondition(error as? TargetResolutionError == .actionUnconfirmed("test",action:"AXToggle"))}
                }
                let actualReads=await reader.reads, actualDispatches=await reader.dispatches, generic=await reader.generic
                let actualProofs=await reader.proofs
                precondition(completed==success && actualReads==1 && actualProofs==proofs && actualDispatches==dispatches && generic==0)
            }
        }
        // Reproduced on M native: opposite On, same retained generation, but
        // logical name changed after accepting the single toggle.
        for action in ["AXPress", "AXToggle"] {
            let changed=Reader(off,on,identityMatches:false), h=Harness(accessibility:changed)
            do {
                try await ActionWindowContext.$current.withValue(scope) {try await h.go(action,on:element)}
                preconditionFailure("Opposite checkbox bit alone is not target identity")
            } catch {precondition(error as? TargetResolutionError == .actionUnconfirmed("test",action:"AXToggle"))}
            let sends=await changed.dispatches, reads=await changed.reads, proofs=await changed.proofs, generic=await changed.generic
            precondition(sends==1 && reads==1 && proofs==1 && generic==0)
        }
        let reader = Reader(off,on), harness=Harness(accessibility:reader)
        try! await harness.go("AXPress",on:element) // non-window-bound original path
        try! await ActionWindowContext.$current.withValue(scope) {
            try await harness.go("AXPress",on:.init(id:"not-a-checkbox",role:.other))
        }
        let fallback=await reader.generic, reads=await reader.reads, proofs=await reader.proofs
        precondition(fallback==2 && reads==0 && proofs==0)
        let row=ScreenElement(id:"test",role:.row)
        let notSelected=BoundSelectionReading.known(.init(selected:false,handleGeneration:7,nativeType:15))
        let selected=BoundSelectionReading.known(.init(selected:true,handleGeneration:7,nativeType:15))
        let recycled=BoundSelectionReading.known(.init(selected:true,handleGeneration:8,nativeType:15))
        let changedType=BoundSelectionReading.known(.init(selected:true,handleGeneration:7,nativeType:14))
        struct SelectionCase {
            let before, after:BoundSelectionReading
            let err:FakeFailure?
            let fallback:Bool
            let expected:Bool?
            let failure:TargetResolutionError?
            let sends:Int
            let noOp:Bool
        }
        let noSend=TargetResolutionError.actionNotSent("test",action:"AXSelect")
        let uncertain=TargetResolutionError.actionUnconfirmed("test",action:"AXSelect")
        let selectionCases:[SelectionCase] = [
            .init(before:notSelected,after:selected,err:nil,fallback:false,expected:true,failure:nil,sends:1,noOp:false),
            .init(before:selected,after:selected,err:nil,fallback:false,expected:true,failure:nil,sends:0,noOp:true),
            .init(before:selected,after:.unavailable,err:nil,fallback:true,expected:nil,failure:noSend,sends:0,noOp:false),
            .init(before:selected,after:recycled,err:nil,fallback:true,expected:nil,failure:noSend,sends:0,noOp:false),
            .init(before:selected,after:changedType,err:nil,fallback:true,expected:nil,failure:noSend,sends:0,noOp:false),
            .init(before:selected,after:notSelected,err:nil,fallback:true,expected:nil,failure:noSend,sends:0,noOp:false),
            .init(before:selected,after:selected,err:.refused,fallback:true,expected:nil,failure:noSend,sends:0,noOp:false),
            .init(before:.unavailable,after:selected,err:nil,fallback:false,expected:nil,failure:noSend,sends:0,noOp:false),
            .init(before:.explicitlyUnsupported,after:selected,err:nil,fallback:true,expected:false,failure:nil,sends:0,noOp:false),
            .init(before:.explicitlyUnsupported,after:selected,err:nil,fallback:false,expected:nil,failure:noSend,sends:0,noOp:false),
            .init(before:notSelected,after:.unavailable,err:nil,fallback:true,expected:nil,failure:uncertain,sends:1,noOp:false),
            .init(before:notSelected,after:notSelected,err:nil,fallback:true,expected:nil,failure:uncertain,sends:1,noOp:false),
            .init(before:notSelected,after:recycled,err:nil,fallback:true,expected:nil,failure:uncertain,sends:1,noOp:false),
            .init(before:notSelected,after:changedType,err:nil,fallback:true,expected:nil,failure:uncertain,sends:1,noOp:false),
            .init(before:notSelected,after:selected,err:.refused,fallback:true,expected:nil,failure:noSend,sends:1,noOp:false),
            .init(before:notSelected,after:selected,err:.ambiguous,fallback:true,expected:nil,failure:uncertain,sends:1,noOp:false),
            .init(before:notSelected,after:selected,err:.unsupported,fallback:true,expected:nil,failure:uncertain,sends:1,noOp:false),
        ]
        for c in selectionCases {
            let r=SelectionReader(c.before,c.after,c.err), h=Harness(accessibility:r), tracker=StepMetadataTracker()
            do {
                let result = try await ActionWindowContext.$current.withValue(scope) {
                    try await h.selection(row,tracker:tracker,fallback:c.fallback)
                }
                precondition(c.failure==nil && result==c.expected)
            } catch {precondition(error as? TargetResolutionError == c.failure)}
            let sends=await r.sends, already=await tracker.already, confirmations=await r.confirmations
            let expectedProof = c.before == selected || (c.sends == 1 && c.err == nil)
            precondition(sends==c.sends && already==c.noOp && confirmations == (expectedProof ? 1 : 0))
            let reads = await r.reads; precondition(reads == 1)
        }
        // Reproduced on K: a selected bit with the same generation/type was
        // credited even when the exact retained content no longer matched.
        let changedContent = SelectionReader(notSelected, selected, identityMatches: false)
        let changedTracker = StepMetadataTracker(), changedHarness = Harness(accessibility: changedContent)
        do {
            _ = try await ActionWindowContext.$current.withValue(scope) {
                try await changedHarness.selection(row, tracker: changedTracker, fallback: true)
            }
            preconditionFailure("Selected bit alone is not target identity")
        } catch { precondition(error as? TargetResolutionError == uncertain) }
        let changedSends = await changedContent.sends, changedProofs = await changedContent.confirmations
        let changedReads = await changedContent.reads, changedNoOp = await changedTracker.already
        precondition(changedSends == 1 && changedProofs == 1 && changedReads == 1 && !changedNoOp)
        let matches=BoundWholeValueComparison(matchesExpected:true,handleGeneration:7,nativeType:8)
        let different=BoundWholeValueComparison(matchesExpected:false,handleGeneration:7,nativeType:8)
        let retired=BoundWholeValueComparison(matchesExpected:true,handleGeneration:9,nativeType:8)
        let differentType=BoundWholeValueComparison(matchesExpected:true,handleGeneration:7,nativeType:9)
        struct WholeCase {
            let old:String?
            let desired:String
            let before,after:BoundWholeValueComparison?
            let error:FakeFailure?
            let expected:TextInsertionError?
            let sends:Int
            let noOp:Bool
        }
        let refusal=TextInsertionError.inputRefused, unknown=TextInsertionError.effectUnconfirmed
        let wholeCases:[WholeCase] = [
            .init(old:"old",desired:"new",before:matches,after:matches,error:nil,expected:nil,sends:1,noOp:false),
            .init(old:"new",desired:"new",before:matches,after:matches,error:nil,expected:nil,sends:0,noOp:true),
            .init(old:"new",desired:"new",before:matches,after:nil,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"new",desired:"new",before:matches,after:different,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"new",desired:"new",before:matches,after:retired,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"new",desired:"new",before:matches,after:differentType,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"new",desired:"new",before:matches,after:matches,error:.refused,expected:refusal,sends:0,noOp:false),
            .init(old:"\u{00e9}",desired:"e\u{0301}",before:matches,after:matches,error:nil,expected:nil,sends:1,noOp:false),
            .init(old:"old",desired:"",before:matches,after:matches,error:nil,expected:nil,sends:1,noOp:false),
            .init(old:nil,desired:"new",before:matches,after:matches,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"***",desired:"new",before:matches,after:matches,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"old",desired:"new\0",before:matches,after:matches,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"old",desired:"new",before:different,after:matches,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"old",desired:"new",before:nil,after:matches,error:nil,expected:refusal,sends:0,noOp:false),
            .init(old:"old",desired:"new",before:matches,after:nil,error:nil,expected:unknown,sends:1,noOp:false),
            .init(old:"old",desired:"new",before:matches,after:different,error:nil,expected:unknown,sends:1,noOp:false),
            .init(old:"old",desired:"new",before:matches,after:retired,error:nil,expected:unknown,sends:1,noOp:false),
            .init(old:"old",desired:"new",before:matches,after:differentType,error:nil,expected:unknown,sends:1,noOp:false),
            .init(old:"old",desired:"new",before:matches,after:matches,error:.refused,expected:refusal,sends:1,noOp:false),
            .init(old:"old",desired:"new",before:matches,after:matches,error:.ambiguous,expected:unknown,sends:1,noOp:false),
            .init(old:"old",desired:"new",before:matches,after:matches,error:.unsupported,expected:unknown,sends:1,noOp:false),
        ]
        for c in wholeCases {
            let field=ScreenElement(id:"test",role:.textField,value:c.old)
            let r=WholeValueReader(c.before,c.after,c.error),h=Harness(accessibility:r),tracker=StepMetadataTracker()
            do {
                let result = try await ActionWindowContext.$current.withValue(scope) {
                    try await h.whole(c.desired,field:field,tracker:tracker)
                }
                precondition(c.expected==nil && result==true)
            } catch {precondition(error as? TextInsertionError==c.expected)}
            let sends=await r.sends, already=await tracker.already, applied=await tracker.applied, confirmations=await r.confirmations
            precondition(sends==c.sends && already==c.noOp && applied==(c.expected==nil && !c.noOp))
            let noOpProof = c.old?.utf16.elementsEqual(c.desired.utf16) == true && c.before == matches
            let acceptedProof = c.sends == 1 && c.error == nil
            precondition(confirmations == (noOpProof || acceptedProof ? 1 : 0))
            let reads=await r.reads; precondition(reads<=1)
        }
        // Reproduced on L: identical complete value and retained generation/type
        // on a recycled logical field were credited with no identity proof.
        let changedField=WholeValueReader(matches,matches,identityMatches:false)
        let changedFieldTracker=StepMetadataTracker(), changedFieldHarness=Harness(accessibility:changedField)
        do {
            _ = try await ActionWindowContext.$current.withValue(scope) {
                try await changedFieldHarness.whole("new",field:.init(id:"test",role:.textField,value:"old"),tracker:changedFieldTracker)
            }
            preconditionFailure("Complete value alone is not target identity after dispatch")
        } catch {precondition(error as? TextInsertionError == unknown)}
        let changedFieldSends=await changedField.sends, changedFieldProofs=await changedField.confirmations
        let changedFieldReads=await changedField.reads, creditedField=await changedFieldTracker.applied
        precondition(changedFieldSends==1 && changedFieldProofs==1 && changedFieldReads==1 && !creditedField)
        print("\(wholeCases.count + 1) Swift whole-value helper cases passed (including exact post-write identity), inert fixture only.")
        print("\(selectionCases.count + 1) Swift selection helper cases passed (including exact post-dispatch identity, no-op and unknown), inert fixture only.")
        print("24 Swift checkbox helper cases passed (22 scoped including exact post-toggle identity, two legacy paths), inert fixture only.")
    }
}
