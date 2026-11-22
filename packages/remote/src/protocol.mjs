// Transport framing and application semantics are versioned independently of runtime bundles.
export const PROTOCOL_VERSION = 3;
// Bump for incompatible RPC, snapshot, or event semantics; additive features use capabilities.
export const API_VERSION = 1;
