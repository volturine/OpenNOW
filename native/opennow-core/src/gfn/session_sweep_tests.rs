//! `session.remote.list` runs without `auth_operation`, so accounts can change under it.
use super::tests::{auth_fixture, test_service};
use super::*;
use std::io::{BufRead, BufReader, Read, Write};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar};

const WAIT: Duration = Duration::from_secs(5);
const REGIONS: usize = 9;

type Operation = fn(&GfnService) -> Result<Value, ServiceError>;

/// A concurrent HTTP fixture that holds session listings until `release`.
#[derive(Default)]
struct Upstream {
    requests: Mutex<Vec<String>>,
    received: Condvar,
    released: Mutex<bool>,
    opened: Condvar,
    /// Session listings carrying this credential are rejected.
    rejected_token: Mutex<Option<&'static str>>,
    stopped: AtomicBool,
}

impl Upstream {
    fn answer(&self, request: &str) -> (u16, Value) {
        self.requests.lock().unwrap().push(request.to_owned());
        self.received.notify_all();
        if request.starts_with("GET /v2/serverInfo ") {
            let names = (0..REGIONS)
                .map(|n| format!("Region {n}"))
                .collect::<Vec<_>>();
            let mut metadata = vec![json!({"key":"gfn-regions","value":names.join(",")})];
            metadata.extend(names.iter().enumerate().map(|(n, name)| {
                json!({"key":name,"value":format!("https://zone{n}.cloudmatchbeta.nvidiagrid.net")})
            }));
            return (
                200,
                json!({"requestStatus":{"statusCode":1,"serverId":"vpc"},"metaData":metadata}),
            );
        }
        if request.starts_with("GET /v2/session ") {
            let released = self.released.lock().unwrap();
            drop(
                self.opened
                    .wait_timeout_while(released, WAIT, |released| !*released)
                    .unwrap(),
            );
            if self
                .rejected_token
                .lock()
                .unwrap()
                .is_some_and(|token| request.contains(&format!("GFNJWT {token}\r\n")))
            {
                return (401, json!({}));
            }
            return (
                200,
                json!({"requestStatus":{"statusCode":1},"sessions":[
                    {"sessionId":"seat-a","status":3,"sessionRequestData":{"appId":123}}
                ]}),
            );
        }
        if request.starts_with("POST /graphql ") {
            return (
                200,
                json!({"data":{"apps":{"items":[],"pageInfo":{"totalCount":0,"hasNextPage":false}}}}),
            );
        }
        if request.starts_with("POST /token ") {
            return (
                200,
                json!({"access_token":"renewed-access","expires_in":3600}),
            );
        }
        if request.starts_with("GET /userinfo ") {
            return (
                200,
                json!({"sub":"account-a","email":"fixture@example.invalid"}),
            );
        }
        (200, json!({}))
    }

    fn wait_for(&self, prefix: &str, count: usize) {
        let requests = self.requests.lock().unwrap();
        let (requests, timeout) = self
            .received
            .wait_timeout_while(requests, WAIT, |requests| {
                requests.iter().filter(|r| r.starts_with(prefix)).count() < count
            })
            .unwrap();
        drop(requests);
        assert!(!timeout.timed_out(), "missing request {prefix}");
    }

    fn release(&self) {
        *self.released.lock().unwrap() = true;
        self.opened.notify_all();
    }

    fn sent(&self, prefix: &str) -> Vec<String> {
        let requests = self.requests.lock().unwrap();
        requests
            .iter()
            .filter(|request| request.starts_with(prefix))
            .cloned()
            .collect()
    }
}

fn read_request(stream: &mut std::net::TcpStream) -> Option<String> {
    stream.set_nonblocking(false).ok()?;
    stream.set_read_timeout(Some(WAIT)).ok()?;
    let mut reader = BufReader::new(stream);
    let mut request = String::new();
    let mut length = 0;
    loop {
        let start = request.len();
        if reader.read_line(&mut request).ok()? == 0 {
            return None;
        }
        let line = request[start..].to_ascii_lowercase();
        if line == "\r\n" {
            break;
        }
        if let Some(value) = line.strip_prefix("content-length:") {
            length = value.trim().parse().ok()?;
        }
    }
    let mut body = vec![0; length];
    reader.read_exact(&mut body).ok()?;
    request.push_str(&String::from_utf8(body).ok()?);
    Some(request)
}

struct Fixture {
    service: std::sync::Arc<GfnService>,
    upstream: Arc<Upstream>,
    path: PathBuf,
    worker: Option<std::thread::JoinHandle<()>>,
}

impl Fixture {
    /// Account A is selected, at generation 7; A and B are both saved.
    fn new() -> Self {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        listener.set_nonblocking(true).unwrap();
        let url = format!("http://{}", listener.local_addr().unwrap());
        let upstream = Arc::new(Upstream::default());
        let remote = upstream.clone();
        let worker = std::thread::spawn(move || {
            while !remote.stopped.load(Ordering::SeqCst) {
                let Ok((mut stream, _)) = listener.accept() else {
                    std::thread::sleep(Duration::from_millis(2));
                    continue;
                };
                let remote = remote.clone();
                std::thread::spawn(move || {
                    let Some(request) = read_request(&mut stream) else {
                        return;
                    };
                    let (status, body) = remote.answer(&request);
                    let body = body.to_string();
                    let _ = write!(
                        stream,
                        "HTTP/1.1 {status} Test\r\nContent-Length: {}\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n{body}",
                        body.len()
                    );
                });
            }
        });
        let (mut service, path) = test_service(&url);
        service.endpoints.token = format!("{url}/token");
        service.endpoints.userinfo = format!("{url}/userinfo");
        service.endpoints.server_info = Some(format!("{url}/v2/serverInfo"));
        service.endpoints.graphql = format!("{url}/graphql");
        service
            .cloudmatch
            .set_test_control_base(url::Url::parse(&url).unwrap());
        for (user, token) in [("account-b", "access-b"), ("account-a", "access-a")] {
            let mut account = auth_fixture(user);
            account.tokens.access_token = token.into();
            service.vault.save(&account).unwrap();
            service.state.lock().unwrap().session = Some(account);
        }
        {
            let mut state = service.state.lock().unwrap();
            state.generation = 7;
            state.restore_attempted = true;
        }
        Self {
            service: std::sync::Arc::new(service),
            upstream,
            path,
            worker: Some(worker),
        }
    }

    /// Runs a sweep and calls `during` once every discovery worker is waiting for its reply.
    fn sweep(&self, during: impl FnOnce()) -> Result<Value, ServiceError> {
        self.sweep_as(crate::requests::Cancellation::default(), during)
    }

    fn sweep_as(
        &self,
        token: crate::requests::Cancellation,
        during: impl FnOnce(),
    ) -> Result<Value, ServiceError> {
        let started = self.upstream.sent("GET /v2/session ").len();
        *self.upstream.released.lock().unwrap() = false;
        std::thread::scope(|threads| {
            let sweep = threads.spawn(|| {
                crate::requests::scope(token, || {
                    self.service.remote_sessions(&json!({}), &json!({}))
                })
            });
            self.upstream.wait_for("GET /v2/session ", started + 4);
            during();
            self.upstream.release();
            sweep.join().unwrap()
        })
    }

    fn switch(&self, user: &str) -> Value {
        self.service
            .switch_account(&json!({"userId":user}))
            .unwrap()
    }

    fn discovery_owner(&self) -> Option<(String, String, u64)> {
        self.service
            .session_routing
            .lock()
            .unwrap()
            .discovery_owner
            .clone()
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        self.upstream.release();
        self.upstream.stopped.store(true, Ordering::SeqCst);
        let result = self.worker.take().unwrap().join();
        let _ = std::fs::remove_dir_all(&self.path);
        if !std::thread::panicking() {
            result.unwrap();
        }
    }
}

fn owner(user: &str, generation: u64) -> Option<(String, String, u64)> {
    Some((DEFAULT_IDP_ID.into(), user.into(), generation))
}

#[test]
fn sweep_does_not_delay_account_reads_and_still_authorizes_its_own_account() {
    let fixture = Fixture::new();
    let result = fixture
        .sweep(|| {
            // Completes while every sweep request is still unanswered.
            let library = fixture
                .service
                .library_catalog(&json!({}), &json!({}))
                .unwrap();
            assert_eq!(library["scope"]["generation"], 7);
        })
        .unwrap();
    assert_eq!(result["sessions"][0]["sessionId"], "seat-a");
    assert_eq!(result["scope"]["userId"], "account-a");
    assert_eq!(result["scope"]["generation"], 7);
    assert_eq!(fixture.discovery_owner(), owner("account-a", 7));
    assert_eq!(
        fixture.upstream.sent("GET /v2/session ").len(),
        REGIONS + 1,
        "every region is still checked once"
    );
}

#[test]
fn account_changes_during_a_sweep_discard_it_and_stop_contacting_regions() {
    type Change = fn(&Fixture);
    let changes: [(&str, Change); 4] = [
        ("switch", |fixture| {
            fixture.switch("account-b");
        }),
        ("return", |fixture| {
            fixture.switch("account-b");
            fixture.switch("account-a");
        }),
        ("logout", |fixture| {
            fixture.service.logout().unwrap();
        }),
        ("clear-cache", |fixture| {
            fixture.service.clear_cache();
        }),
    ];
    for (name, change) in changes {
        let fixture = Fixture::new();
        // An earlier sweep of the same account and generation succeeded.
        fixture.sweep(|| {}).unwrap();
        let before = fixture.upstream.sent("GET /v2/session ").len();
        let service = &fixture.service;
        service
            .cloudmatch
            .seed_discovered_sessions(&[json!({"sessionId":"earlier-seat"})]);
        // The change itself completes while the sweep is still waiting for its regions.
        let error = fixture.sweep(|| change(&fixture)).unwrap_err();
        assert_eq!(error.code, "stale_account", "{name}");
        assert_eq!(fixture.discovery_owner(), owner("account-a", 7), "{name}");
        // The regions that did answer listed `seat-a`; none of that was recorded.
        assert!(
            service
                .cloudmatch
                .discovered_session("earlier-seat")
                .is_some(),
            "{name}"
        );
        let requests = fixture.upstream.sent("GET /v2/session ");
        assert_eq!(requests.len() - before, 4, "{name}");
        assert!(
            requests
                .iter()
                .all(|request| request.contains("GFNJWT access-a\r\n")),
            "{name}"
        );
        // Neither account may act on what A's old sweeps found.
        for operation in [GfnService::claim_session, GfnService::stop_session] {
            let error = operation(&fixture.service, &json!({"sessionId":"seat-a"}), &json!({}))
                .unwrap_err();
            assert!(
                matches!(
                    error.code,
                    "session_owner_mismatch" | "authentication_required"
                ),
                "{name}: {}",
                error.code
            );
        }
        assert!(fixture.upstream.sent("DELETE /v2/").is_empty(), "{name}");
        assert!(fixture.upstream.sent("PUT /v2/").is_empty(), "{name}");
    }
}

#[test]
fn next_account_sweeps_with_its_own_credentials_after_a_discarded_sweep() {
    let fixture = Fixture::new();
    let mut generation = 0;
    let error = fixture
        .sweep(|| {
            generation = fixture.switch("account-b")["generation"].as_u64().unwrap();
        })
        .unwrap_err();
    assert_eq!(error.code, "stale_account");
    assert_eq!(fixture.discovery_owner(), None);
    let before = fixture.upstream.sent("GET /v2/session ").len();
    let result = fixture.sweep(|| {}).unwrap();
    assert_eq!(result["scope"]["userId"], "account-b");
    assert_eq!(fixture.discovery_owner(), owner("account-b", generation));
    assert!(
        fixture.upstream.sent("GET /v2/session ")[before..]
            .iter()
            .all(|request| request.contains("GFNJWT access-b\r\n"))
    );
}

#[test]
fn rejected_sweep_renews_its_own_account_once() {
    let fixture = Fixture::new();
    *fixture.upstream.rejected_token.lock().unwrap() = Some("access-a");
    let result = fixture.sweep(|| {}).unwrap();
    assert_eq!(result["scope"]["userId"], "account-a");
    assert_eq!(fixture.discovery_owner(), owner("account-a", 7));
    assert_eq!(fixture.upstream.sent("POST /token ").len(), 1);
    assert!(
        fixture
            .upstream
            .sent("GET /v2/session ")
            .last()
            .unwrap()
            .contains("GFNJWT renewed-access\r\n")
    );
}

#[test]
fn rejected_sweep_never_renews_the_account_selected_while_it_waited() {
    let fixture = Fixture::new();
    *fixture.upstream.rejected_token.lock().unwrap() = Some("access-a");
    let service = &fixture.service;
    std::thread::scope(|threads| {
        let sweep = threads.spawn(|| service.remote_sessions(&json!({}), &json!({})));
        fixture.upstream.wait_for("GET /v2/session ", 4);
        // Hold account changes, as a switch does, until the rejected sweep waits to renew.
        let operation = service.auth_operation.lock().unwrap();
        fixture.upstream.release();
        fixture.upstream.wait_for("GET /v2/session ", REGIONS + 1);
        std::thread::sleep(Duration::from_millis(100));
        {
            let mut state = service.state.lock().unwrap();
            state.session = service.vault.load("account-b").unwrap();
            state.generation += 1;
        }
        drop(operation);
        assert_eq!(sweep.join().unwrap().unwrap_err().code, "stale_account");
    });
    assert!(fixture.upstream.sent("POST /token ").is_empty());
}

#[test]
fn rejected_sweep_reuses_a_credential_another_request_already_renewed() {
    let fixture = Fixture::new();
    *fixture.upstream.rejected_token.lock().unwrap() = Some("access-a");
    fixture
        .sweep(|| {
            fixture
                .service
                .authenticated_snapshot(TokenPurpose::ServiceId, true)
                .unwrap();
        })
        .unwrap();
    assert_eq!(fixture.discovery_owner(), owner("account-a", 7));
    assert_eq!(fixture.upstream.sent("POST /token ").len(), 1);
}

#[test]
fn sweep_records_nothing_while_an_account_change_is_in_progress() {
    let fixture = Fixture::new();
    let service = &fixture.service;
    service
        .cloudmatch
        .seed_discovered_sessions(&[json!({"sessionId":"earlier-seat"})]);
    std::thread::scope(|threads| {
        let sweep = threads.spawn(|| service.remote_sessions(&json!({}), &json!({})));
        fixture.upstream.wait_for("GET /v2/session ", 4);
        // Every region answers while a switch holds the account but has not changed it yet.
        let operation = service.auth_operation.lock().unwrap();
        fixture.upstream.release();
        fixture.upstream.wait_for("GET /v2/session ", REGIONS + 1);
        std::thread::sleep(Duration::from_millis(100));
        assert!(!sweep.is_finished());
        assert!(service.cloudmatch.discovered_session("seat-a").is_none());
        {
            let mut state = service.state.lock().unwrap();
            state.session = service.vault.load("account-b").unwrap();
            state.generation += 1;
        }
        drop(operation);
        assert_eq!(sweep.join().unwrap().unwrap_err().code, "stale_account");
    });
    assert!(service.cloudmatch.discovered_session("seat-a").is_none());
    assert!(
        service
            .cloudmatch
            .discovered_session("earlier-seat")
            .is_some()
    );
    assert_eq!(fixture.discovery_owner(), None);
}

#[test]
fn sweep_still_needs_the_signed_in_provider_in_a_loaded_directory() {
    let fixture = Fixture::new();
    fixture.upstream.release();
    let service = &fixture.service;
    let sweep = || service.remote_sessions(&json!({}), &json!({}));
    service.state.lock().unwrap().providers[0].idp_id = "another-provider".into();
    assert_eq!(sweep().unwrap_err().code, "provider_unavailable");
    assert!(fixture.upstream.sent("GET /v2/").is_empty());
}

#[test]
fn token_renewed_by_another_request_does_not_disturb_the_sweep() {
    let fixture = Fixture::new();
    let result = fixture
        .sweep(|| {
            let (renewed, generation) = fixture
                .service
                .authenticated_snapshot(TokenPurpose::ServiceId, true)
                .unwrap();
            assert_eq!(renewed.tokens.service_token(), "renewed-access");
            assert_eq!(generation, 7);
        })
        .unwrap();
    assert_eq!(result["scope"]["userId"], "account-a");
    assert_eq!(fixture.discovery_owner(), owner("account-a", 7));
}

#[test]
fn active_seat_keeps_its_owner_and_credentials_across_a_switch_during_a_sweep() {
    let fixture = Fixture::new();
    let service = &fixture.service;
    let seat = json!({"sessionId":"seat-a","status":3,"streamingBaseUrl":DEFAULT_STREAMING_URL});
    service.cloudmatch.seed_owned_session(seat.clone());
    let account = service.state.lock().unwrap().session.clone().unwrap();
    service.session_routing.lock().unwrap().active_owner =
        Some(ActiveSeatOwner::capture(account, 7, &seat, None).unwrap());
    let error = fixture
        .sweep(|| {
            fixture.switch("account-b");
        })
        .unwrap_err();
    assert_eq!(error.code, "stale_account");
    {
        let routing = service.session_routing.lock().unwrap();
        let owner = routing.active_owner.as_ref().unwrap();
        assert_eq!(owner.auth.user.user_id, "account-a");
        assert_eq!(owner.session_id, "seat-a");
    }
    assert_eq!(service.active_session().unwrap()["session"], Value::Null);
    let stopped = service.stop_session(&json!({}), &json!({})).unwrap();
    assert_eq!(stopped["stopped"], true);
    let deletes = fixture.upstream.sent("DELETE /v2/session/seat-a ");
    assert_eq!(deletes.len(), 1);
    assert!(deletes[0].contains("GFNJWT access-a\r\n"));
}

#[test]
fn seat_operations_wait_for_a_sweep_without_deadlock() {
    let fixture = Fixture::new();
    let service = &fixture.service;
    let (done_tx, done_rx) = std::sync::mpsc::channel();
    std::thread::scope(|threads| {
        let sweep = threads.spawn(|| service.remote_sessions(&json!({}), &json!({})));
        fixture.upstream.wait_for("GET /v2/session ", 4);
        // Allocation stays excluded for the whole sweep.
        assert_eq!(
            service
                .create_session(&json!({}), &json!({}), |settings| Ok(settings.clone()))
                .unwrap_err()
                .code,
            "session_update_busy"
        );
        let operations: [Operation; 5] = [
            GfnService::active_session,
            |service| service.poll_session(&json!({"sessionId":"other"})),
            |service| service.claim_session(&json!({"sessionId":"other"}), &json!({})),
            |service| service.stop_session(&json!({"sessionId":"other"}), &json!({})),
            |service| service.remote_sessions(&json!({}), &json!({})),
        ];
        for operation in operations {
            let done = done_tx.clone();
            threads.spawn(move || done.send(operation(service).is_ok()).unwrap());
        }
        assert!(
            done_rx.recv_timeout(Duration::from_millis(200)).is_err(),
            "a seat operation overlapped the sweep"
        );
        service.library_catalog(&json!({}), &json!({})).unwrap();
        fixture.upstream.release();
        assert!(sweep.join().unwrap().is_ok());
        for _ in operations {
            done_rx.recv_timeout(WAIT).expect("deadlock");
        }
    });
}

#[test]
fn cancelled_sweep_stops_and_releases_seat_operations() {
    let fixture = Fixture::new();
    let requests = Arc::new(crate::requests::Requests::default());
    let permit = requests.admit("sweep", "session.remote.list").unwrap();
    let error = fixture
        .sweep_as(permit.token.clone(), || requests.cancel("sweep"))
        .unwrap_err();
    assert_eq!(error.code, "cancelled");
    assert_eq!(fixture.discovery_owner(), None);
    assert_eq!(fixture.upstream.sent("GET /v2/session ").len(), 4);
    assert_eq!(
        fixture.service.active_session().unwrap()["session"],
        Value::Null
    );
    assert!(fixture.sweep(|| {}).is_ok());
}
