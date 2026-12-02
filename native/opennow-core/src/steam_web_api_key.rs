//! The Steam Web API key that searches for community controller layouts carry.
//!
//! Every Steam account can create one for free, and Steam answers layout searches only with
//! one. It is kept in the OS credential store; when that store is unavailable it is held in
//! memory for this run instead. It is never written to disk in plain text.

use crate::DispatchResult;
use serde_json::{Value, json};
use std::sync::Mutex;

const SERVICE: &str = "app.opennow.steam-web-api";
const ACCOUNT: &str = "web-api-key";
// Steam's keys are 32 hexadecimal characters; this leaves room without accepting arbitrary text.
const MAXIMUM_KEY_CHARS: usize = 128;

pub fn handles(method: &str) -> bool {
    matches!(method, "steam.webApiKey.get" | "steam.webApiKey.set")
}

trait KeyStore: Send + Sync {
    fn get(&self) -> Result<Option<String>, ()>;
    fn set(&self, key: &str) -> Result<(), ()>;
    fn delete(&self) -> Result<(), ()>;
}

struct OsKeyStore;

impl OsKeyStore {
    fn entry() -> Result<keyring::Entry, ()> {
        keyring::Entry::new(SERVICE, ACCOUNT).map_err(|_| ())
    }
}

impl KeyStore for OsKeyStore {
    fn get(&self) -> Result<Option<String>, ()> {
        match Self::entry()?.get_password() {
            Ok(key) => Ok(Some(key)),
            Err(keyring::Error::NoEntry) => Ok(None),
            Err(_) => Err(()),
        }
    }

    fn set(&self, key: &str) -> Result<(), ()> {
        Self::entry()?.set_password(key).map_err(|_| ())
    }

    fn delete(&self) -> Result<(), ()> {
        match Self::entry()?.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(_) => Err(()),
        }
    }
}

pub struct SteamWebApiKey {
    store: Box<dyn KeyStore>,
    // The key for this run when the OS store could not take it. It wins over the store.
    memory: Mutex<Option<String>>,
}

impl SteamWebApiKey {
    pub fn new() -> Self {
        Self::with_store(Box::new(OsKeyStore))
    }

    fn with_store(store: Box<dyn KeyStore>) -> Self {
        Self {
            store,
            memory: Mutex::new(None),
        }
    }

    pub fn dispatch(&self, method: &str, params: &Value) -> DispatchResult {
        match method {
            "steam.webApiKey.get" => Ok((self.get(), None)),
            "steam.webApiKey.set" => self.set(params).map(|value| (value, None)),
            _ => Err((
                "unknown_method".to_owned(),
                format!("Unknown Steam method {method}"),
            )),
        }
    }

    // `storage` says where the key lives: `secure-store`, `memory` (this run only), `none`, or
    // `unavailable` when the OS store could not be read.
    fn get(&self) -> Value {
        let memory = self.memory.lock().expect("Steam key poisoned");
        if let Some(key) = memory.as_ref() {
            return json!({"key":key, "storage":"memory"});
        }
        match self.store.get() {
            Ok(Some(key)) => json!({"key":key, "storage":"secure-store"}),
            Ok(None) => json!({"key":"", "storage":"none"}),
            Err(()) => json!({"key":"", "storage":"unavailable"}),
        }
    }

    fn set(&self, params: &Value) -> Result<Value, (String, String)> {
        let key = params["key"]
            .as_str()
            .ok_or((
                "invalid_params".to_owned(),
                "steam.webApiKey.set requires a key".to_owned(),
            ))?
            .trim();
        if key.chars().count() > MAXIMUM_KEY_CHARS || !key.chars().all(|c| c.is_ascii_graphic()) {
            return Err((
                "invalid_params".to_owned(),
                "That is not a Steam Web API key".to_owned(),
            ));
        }
        let mut memory = self.memory.lock().expect("Steam key poisoned");
        if key.is_empty() {
            *memory = None;
            return self
                .store
                .delete()
                .map(|()| json!({"storage":"none"}))
                .map_err(|()| {
                    (
                        "steam_key_store_failed".to_owned(),
                        "The OS credential store could not remove the Steam Web API key".to_owned(),
                    )
                });
        }
        match self.store.set(key) {
            Ok(()) => {
                *memory = None;
                Ok(json!({"storage":"secure-store"}))
            }
            Err(()) => {
                *memory = Some(key.to_owned());
                Ok(json!({"storage":"memory"}))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    #[derive(Default)]
    struct MemoryStore {
        key: Mutex<Option<String>>,
        unavailable: bool,
    }

    impl KeyStore for Arc<MemoryStore> {
        fn get(&self) -> Result<Option<String>, ()> {
            if self.unavailable {
                return Err(());
            }
            Ok(self.key.lock().unwrap().clone())
        }
        fn set(&self, key: &str) -> Result<(), ()> {
            if self.unavailable {
                return Err(());
            }
            *self.key.lock().unwrap() = Some(key.to_owned());
            Ok(())
        }
        fn delete(&self) -> Result<(), ()> {
            if self.unavailable {
                return Err(());
            }
            *self.key.lock().unwrap() = None;
            Ok(())
        }
    }

    fn call(keys: &SteamWebApiKey, method: &str, params: Value) -> DispatchResult {
        assert!(handles(method));
        keys.dispatch(method, &params)
    }

    #[test]
    fn key_is_kept_in_the_store_trimmed_and_cleared_by_an_empty_one() {
        let store = Arc::new(MemoryStore::default());
        let keys = SteamWebApiKey::with_store(Box::new(Arc::clone(&store)));
        let read = |keys: &SteamWebApiKey| call(keys, "steam.webApiKey.get", json!({})).unwrap().0;
        assert_eq!(read(&keys), json!({"key":"", "storage":"none"}));

        let saved = call(
            &keys,
            "steam.webApiKey.set",
            json!({"key":"  0123456789ABCDEF0123456789ABCDEF \n"}),
        );
        assert_eq!(saved.unwrap(), (json!({"storage":"secure-store"}), None));
        assert_eq!(
            store.key.lock().unwrap().as_deref(),
            Some("0123456789ABCDEF0123456789ABCDEF")
        );
        assert!(
            keys.memory.lock().unwrap().is_none(),
            "a stored key is not also held in memory"
        );
        // A new run reads it back from the store.
        let restarted = SteamWebApiKey::with_store(Box::new(Arc::clone(&store)));
        assert_eq!(
            read(&restarted),
            json!({"key":"0123456789ABCDEF0123456789ABCDEF", "storage":"secure-store"})
        );

        let cleared = call(&keys, "steam.webApiKey.set", json!({"key":""})).unwrap();
        assert_eq!(cleared.0, json!({"storage":"none"}));
        assert!(store.key.lock().unwrap().is_none());
        assert_eq!(read(&keys), json!({"key":"", "storage":"none"}));
    }

    #[test]
    fn key_falls_back_to_memory_when_the_store_is_unavailable() {
        let store = Arc::new(MemoryStore {
            unavailable: true,
            ..Default::default()
        });
        let keys = SteamWebApiKey::with_store(Box::new(Arc::clone(&store)));
        assert_eq!(
            call(&keys, "steam.webApiKey.get", json!({})).unwrap().0,
            json!({"key":"", "storage":"unavailable"})
        );
        let saved = call(&keys, "steam.webApiKey.set", json!({"key":"ABC123"})).unwrap();
        assert_eq!(saved.0, json!({"storage":"memory"}));
        assert_eq!(
            call(&keys, "steam.webApiKey.get", json!({})).unwrap().0,
            json!({"key":"ABC123", "storage":"memory"})
        );
        // Only for this run: a restart finds nothing.
        let restarted = SteamWebApiKey::with_store(Box::new(Arc::clone(&store)));
        assert_eq!(
            call(&restarted, "steam.webApiKey.get", json!({}))
                .unwrap()
                .0["key"],
            ""
        );
        // Clearing forgets the memory copy even though the store cannot be reached.
        let cleared = call(&keys, "steam.webApiKey.set", json!({"key":""}));
        assert_eq!(cleared.unwrap_err().0, "steam_key_store_failed");
        assert!(keys.memory.lock().unwrap().is_none());
    }

    #[test]
    fn malformed_keys_are_refused_and_change_nothing() {
        let store = Arc::new(MemoryStore::default());
        let keys = SteamWebApiKey::with_store(Box::new(Arc::clone(&store)));
        call(&keys, "steam.webApiKey.set", json!({"key":"KEEP"})).unwrap();
        for params in [
            json!({}),
            json!({"key":7}),
            json!({"key":"two words"}),
            json!({"key":"line\nbreak"}),
            json!({"key":"ключ"}),
            json!({"key":"A".repeat(MAXIMUM_KEY_CHARS + 1)}),
        ] {
            let error = call(&keys, "steam.webApiKey.set", params.clone()).unwrap_err();
            assert_eq!(error.0, "invalid_params", "{params}");
        }
        assert_eq!(store.key.lock().unwrap().as_deref(), Some("KEEP"));
        assert!(
            call(
                &keys,
                "steam.webApiKey.set",
                json!({"key":"A".repeat(MAXIMUM_KEY_CHARS)})
            )
            .is_ok()
        );
        assert!(!handles("steam.webApiKey.delete"));
    }
}
