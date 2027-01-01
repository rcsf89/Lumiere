/// Pure sequencing of a GDI bitmap selection and scoped image read. The
/// production caller owns both handles and releases the DC before the bitmap.
/// No result can escape after refusal, failed restoration or a late read.
enum WindowsCaptureLifetime {
    static func renderAndRead<Original, Output>(select: () throws -> Original,
        restore: (Original) throws -> Void, verify: () throws -> Void,
        render: () throws -> Void, read: () throws -> Output) throws -> Output {
        let original = try select()
        var selected = true
        defer { if selected { try? restore(original) } }
        // Admission can expire while creating/selecting GDI objects.
        try verify()
        try render()
        try verify()
        // GetDIBits requires a bitmap not selected into any DC.
        try restore(original)
        selected = false
        try verify()
        let output = try read()
        try verify()
        return output
    }
}
