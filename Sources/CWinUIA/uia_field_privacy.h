#pragma once

// Pure decision used only while collecting a UIA node. A missing privacy
// property is not evidence that the control is plain. Resolve the real
// control type before making this decision, never after reading its value.
namespace lumiere_uia_field_privacy {
// VARIANT_BOOL accepts precisely 0 and -1; a default or malformed response
// must not overwrite previously held evidence with a false decision.
inline bool explicitBool(bool exactlyOK, bool boolVariant, int raw, bool& out) {
    if (!exactlyOK || !boolVariant || (raw != 0 && raw != -1)) return false;
    out = raw == -1;
    return true;
}

template <class ResolveType, class IdentifyRole>
bool classify(int& type, int editType, int documentType, int customType, bool passwordKnown, bool password,
              bool focusabilityKnown, bool focusable, bool hasText, bool hasValue,
              ResolveType&& resolveType, IdentifyRole&& identifyRole) {
    if (type <= 0) type = resolveType();
    const bool knownRole = identifyRole(type);
    if (passwordKnown) return password;
    return !knownRole || type <= 0 || type == editType || type == documentType || type == customType
        || !focusabilityKnown || focusable || hasText || hasValue;
}
}
