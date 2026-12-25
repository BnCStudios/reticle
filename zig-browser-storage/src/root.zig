//! Module map:
//! - origin.zig: origins and same-site checks
//! - policy.zig: CORS and Content-Security-Policy
//! - cookie.zig: cookie jar
//! - storage.zig: localStorage, sessionStorage and their events
//! - snapshot.zig: saved profiles
//! - cache.zig: CacheStorage
//! - indexeddb.zig: databases of an origin: open, delete, begin a transaction
//! - idb_types.zig: limits, errors, options and results of IndexedDB
//! - idb_key.zig: keys, key ranges and keys inside JSON values
//! - idb_store.zig: stored records, indexes, object stores and databases
//! - idb_schedule.zig: which transactions are alive and which may run
//! - idb_transaction.zig: every operation inside a transaction
//! - *_tests.zig: tests of the concern in the name; tests.zig lists them

pub const origin = @import("origin.zig");
pub const policy = @import("policy.zig");
pub const cookie = @import("cookie.zig");
pub const storage = @import("storage.zig");
const snapshot = @import("snapshot.zig");
pub const cache = @import("cache.zig");
pub const indexeddb = @import("indexeddb.zig");

pub const Origin = origin.Origin;
pub const ParsedUrl = origin.ParsedUrl;

pub const CorsRequest = policy.CorsRequest;
pub const CorsResponseHeaders = policy.CorsResponseHeaders;
pub const CorsDecision = policy.CorsDecision;
pub const CspPolicy = policy.CspPolicy;
pub const CspDirective = policy.Directive;
pub const CspViolation = policy.CspViolation;

pub const CookieJar = cookie.CookieJar;
pub const CookieLimits = cookie.CookieLimits;

pub const StorageManager = storage.StorageManager;
pub const StorageArea = storage.StorageArea;
pub const StorageLimits = storage.StorageLimits;
pub const StorageEvent = storage.StorageEvent;

pub const ProfileSnapshot = snapshot.ProfileSnapshot;
pub const PermissionState = snapshot.PermissionState;

pub const CacheStorage = cache.CacheStorage;
pub const CacheHandle = cache.CacheHandle;
pub const CacheLimits = cache.CacheLimits;
pub const CacheHeader = cache.CacheHeader;
pub const CacheRequest = cache.CacheRequest;
pub const CacheResponse = cache.CacheResponse;
pub const CacheQueryOptions = cache.CacheQueryOptions;
pub const MatchedResponse = cache.MatchedResponse;

pub const IdbFactory = indexeddb.IdbFactory;
pub const IdbLimits = indexeddb.IdbLimits;
pub const IdbKey = indexeddb.IdbKey;
pub const IdbKeyRange = indexeddb.IdbKeyRange;
pub const IdbTransaction = indexeddb.IdbTransaction;
pub const TransactionMode = indexeddb.TransactionMode;
pub const ObjectStoreOptions = indexeddb.ObjectStoreOptions;
pub const IndexOptions = indexeddb.IndexOptions;
