#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <aclapi.h>
#include "lumiere_storage.h"

// Keep a DELETE handle to the exact object we created. Neither rename nor
// cleanup ever reopens the staging name, even after the writer is closed.
uint32_t lumiere_publish(const uint16_t *destination, const uint16_t *temporary,
                         const void *bytes, size_t count, int replace, const char **stage) {
    const WCHAR *path = (const WCHAR *)destination;
    const DWORD length = (DWORD)(wcslen(path) * sizeof(WCHAR));
    const DWORD size = sizeof(FILE_RENAME_INFO) + length;
    *stage = "allocate";
    FILE_RENAME_INFO *rename = LocalAlloc(LPTR, size);
    if (!rename) return ERROR_OUTOFMEMORY;
    rename->ReplaceIfExists = replace != 0;
    rename->FileNameLength = length;
    memcpy(rename->FileName, path, length);

    DWORD error = ERROR_SUCCESS;
    HANDLE writer = INVALID_HANDLE_VALUE, publication = INVALID_HANDLE_VALUE;
    PSECURITY_DESCRIPTOR descriptor = NULL;
    HANDLE existing = INVALID_HANDLE_VALUE;
    if (replace) {
        // Ask Windows for delete access explicitly. FileRenameInfo alone can
        // collapse a destination sharing conflict into ERROR_ACCESS_DENIED.
        *stage = "open-destination";
        existing = CreateFileW(path, READ_CONTROL | DELETE,
                               FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                               NULL, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, NULL);
        if (existing == INVALID_HANDLE_VALUE) {
            error = GetLastError();
            if (error != ERROR_FILE_NOT_FOUND) goto done;
            rename->ReplaceIfExists = FALSE;
        } else {
            *stage = "read-dacl";
            DWORD needed = 0;
            GetKernelObjectSecurity(existing, DACL_SECURITY_INFORMATION, NULL, 0, &needed);
            error = GetLastError();
            if (error != ERROR_INSUFFICIENT_BUFFER) goto done;
            descriptor = LocalAlloc(LPTR, needed);
            if (!descriptor) { error = ERROR_OUTOFMEMORY; goto done; }
            if (!GetKernelObjectSecurity(existing, DACL_SECURITY_INFORMATION, descriptor, needed, &needed)) goto failed;
            if (!CloseHandle(existing)) goto failed;
            existing = INVALID_HANDLE_VALUE;
        }
    }

    *stage = "create";
    // Hold DELETE from creation through rename, denying another rename.
    // Foundation readers share DELETE. Do not carry an exclusive write open
    // over the publication boundary (DuplicateHandle shares the file object).
    publication = CreateFileW((const WCHAR *)temporary, DELETE,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                              CREATE_NEW, FILE_ATTRIBUTE_NORMAL, NULL);
    if (publication == INVALID_HANDLE_VALUE) goto failed;
    *stage = "open-writer";
    writer = ReOpenFile(publication, GENERIC_WRITE | WRITE_DAC, FILE_SHARE_DELETE, 0);
    if (writer == INVALID_HANDLE_VALUE) goto failed;
    // A new file inherits the private directory's ACL. Preserve a restricted
    // existing ACL before writing even the first byte.
    *stage = "apply-dacl";
    if (descriptor) {
        SECURITY_DESCRIPTOR_CONTROL control;
        DWORD revision;
        BOOL present, defaulted;
        PACL acl;
        if (!GetSecurityDescriptorControl(descriptor, &control, &revision) ||
            !GetSecurityDescriptorDacl(descriptor, &present, &acl, &defaulted)) goto failed;
        if (!present) { error = ERROR_INVALID_ACL; goto done; }
        SECURITY_INFORMATION flags = DACL_SECURITY_INFORMATION;
        if (control & SE_DACL_PROTECTED) flags |= PROTECTED_DACL_SECURITY_INFORMATION;
        error = SetSecurityInfo(writer, SE_FILE_OBJECT, flags, NULL, NULL, acl, NULL);
        if (error) goto done;
    }
    *stage = "write";
    while (count) {
        DWORD n = 0;
        if (!WriteFile(writer, bytes, (DWORD)min(count, MAXDWORD), &n, NULL)) goto failed;
        if (!n) { error = ERROR_WRITE_FAULT; goto done; }
        bytes = (const BYTE *)bytes + n;
        count -= n;
    }
    *stage = "flush";
    if (!FlushFileBuffers(writer)) goto failed;
    *stage = "close";
    if (!CloseHandle(writer)) goto failed;
    writer = INVALID_HANDLE_VALUE;

    *stage = "rename";
    if (!SetFileInformationByHandle(publication, FileRenameInfo, rename, size)) goto failed;
    error = ERROR_SUCCESS;
    goto done;

failed:
    error = GetLastError();
done:
    if (error && publication != INVALID_HANDLE_VALUE) {
        FILE_DISPOSITION_INFO discard = { TRUE };
        SetFileInformationByHandle(publication, FileDispositionInfo, &discard, sizeof(discard));
    }
    if (publication != INVALID_HANDLE_VALUE) CloseHandle(publication);
    if (writer != INVALID_HANDLE_VALUE) CloseHandle(writer);
    if (existing != INVALID_HANDLE_VALUE) CloseHandle(existing);
    LocalFree(descriptor);
    LocalFree(rename);
    return error;
}
