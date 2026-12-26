//! Which account reads a launch inspection sends, and which of them overlap.
use super::tests::{auth_fixture, test_service};
use super::*;
use std::io::{BufRead, BufReader, Read, Write};
use std::sync::{Arc, Condvar};

const WAIT: Duration = Duration::from_secs(5);
/// Shorter than the client's 5 s limit, so an inspection that waits does see the reply.
const SLOW_MEMBERSHIP: Duration = Duration::from_secs(4);

#[derive(Clone, Copy)]
struct Scenario {
    tier: &'static str,
    membership: &'static str,
    ownership: &'static str,
    variant_status: &'static str,
    /// Hold the connections and membership replies until both requests have arrived.
    overlap: bool,
    /// Answer the membership request only after `SLOW_MEMBERSHIP`.
    slow_membership: bool,
    link_required: bool,
    connections_status: u16,
    subscription_status: u16,
}

const PAID: Scenario = Scenario {
    tier: "Performance",
    membership: "ULTIMATE",
    ownership: "MANUAL",
    variant_status: "AVAILABLE",
    overlap: true,
    slow_membership: false,
    link_required: false,
    connections_status: 200,
    subscription_status: 200,
};

#[derive(Default)]
struct Upstream {
    requests: Mutex<Vec<&'static str>>,
    arrived: Condvar,
}

impl Upstream {
    fn count(&self, name: &str) -> usize {
        let requests = self.requests.lock().unwrap();
        requests.iter().filter(|request| **request == name).count()
    }

    fn answer(&self, request: &str, scenario: Scenario, held: &dyn Fn()) -> (u16, Value) {
        let (name, status, body) = if request.starts_with("GET /v2/serverInfo ") {
            (
                "vpc",
                200,
                json!({"requestStatus":{"serverId":"fixture-vpc"}}),
            )
        } else if request.starts_with("GET /subscription") {
            (
                "subscription",
                scenario.subscription_status,
                json!({"membershipTier":scenario.membership,
                    "currentSubscriptionState":{"isGamePlayAllowed":true}}),
            )
        } else if request.contains("OpenNowGame") {
            (
                "game",
                200,
                json!({"data":{"apps":{"items":[{"id":"game","title":"Fixture",
                "gfn":{"playabilityState":"PLAYABLE","minimumMembershipTierLabel":scenario.tier},
                "variants":[{"id":"123","appStore":"STEAM","gfn":{"status":scenario.variant_status,
                    "library":{"status":scenario.ownership,"selected":true,"playStatus":"PLAYABLE"}}}]}]}}}),
            )
        } else if request.contains("appStoreDefinitions") {
            (
                "definitions",
                200,
                json!({"data":{"appStoreDefinitions":[{"store":"STEAM","label":"Steam","features":[],
                    "accountLinkingMetadata":{"isRequired":scenario.link_required}}]}}),
            )
        } else if request.contains("genreDefinitions") {
            ("definitions", 200, json!({"data":{"genreDefinitions":[]}}))
        } else if request.contains("subscriptionDefinitions") {
            (
                "definitions",
                200,
                json!({"data":{"subscriptionDefinitions":[]}}),
            )
        } else {
            assert!(request.contains("userAccount"), "unexpected {request}");
            (
                "connections",
                scenario.connections_status,
                json!({"data":{"userAccount":{"storesData":[],"subscriptions":[]}}}),
            )
        };
        self.requests.lock().unwrap().push(name);
        self.arrived.notify_all();
        if scenario.overlap && matches!(name, "connections" | "subscription") {
            let requests = self.requests.lock().unwrap();
            let (requests, timeout) = self
                .arrived
                .wait_timeout_while(requests, WAIT, |requests| {
                    !(requests.contains(&"connections") && requests.contains(&"subscription"))
                })
                .unwrap();
            drop(requests);
            if timeout.timed_out() {
                return (599, json!({}));
            }
            if name == "connections" {
                held();
            }
        }
        if scenario.slow_membership && name == "subscription" {
            std::thread::sleep(SLOW_MEMBERSHIP);
            self.requests.lock().unwrap().push("membership answered");
        }
        (status, body)
    }
}

/// Inspects the fixture game. `held` runs while both account reads wait for their replies.
fn inspect(
    scenario: Scenario,
    held: impl Fn(&GfnService) + Send + Sync + 'static,
    token: crate::requests::Cancellation,
) -> (Result<Value, ServiceError>, Arc<Upstream>) {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let (mut service, path) = test_service(&url);
    service.endpoints.server_info = Some(format!("{url}/v2/serverInfo"));
    service.endpoints.graphql = format!("{url}/graphql");
    service.endpoints.subscription = format!("{url}/subscription");
    {
        let mut state = service.state.lock().unwrap();
        state.session = Some(auth_fixture("account-a"));
        state.generation = 7;
        state.restore_attempted = true;
    }
    let service = Arc::new(service);
    let upstream = Arc::new(Upstream::default());
    let held = Arc::new(held);
    let (remote, owner) = (upstream.clone(), Arc::downgrade(&service));
    // Blocks in `accept` until the test process ends.
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let (mut stream, remote) = (stream.unwrap(), remote.clone());
            let (owner, held) = (owner.clone(), held.clone());
            std::thread::spawn(move || {
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut request = String::new();
                let mut length = 0;
                while !request.ends_with("\r\n\r\n") {
                    let start = request.len();
                    if reader.read_line(&mut request).unwrap_or(0) == 0 {
                        return;
                    }
                    let line = request[start..].to_ascii_lowercase();
                    if let Some(value) = line.strip_prefix("content-length:") {
                        length = value.trim().parse().unwrap();
                    }
                }
                let mut body = vec![0; length];
                reader.read_exact(&mut body).unwrap();
                request.push_str(&String::from_utf8(body).unwrap());
                let (status, body) = remote.answer(&request, scenario, &|| {
                    held(&owner.upgrade().expect("inspection is running"))
                });
                let body = body.to_string();
                let _ = write!(
                    stream,
                    "HTTP/1.1 {status} Test\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
            });
        }
    });
    let result = crate::requests::scope(token, || {
        service.catalog_launch_inspect(&json!({"appId":"game","variantId":"123"}), &json!({}))
    });
    let _ = std::fs::remove_dir_all(path);
    (result, upstream)
}

#[test]
fn inspection_overlaps_the_two_account_reads_only_when_it_needs_both() {
    let free = Scenario {
        tier: "Free",
        overlap: false,
        ..PAID
    };
    let unowned = Scenario {
        ownership: "NOT_OWNED",
        overlap: false,
        ..PAID
    };
    let patching = Scenario {
        variant_status: "PATCHING",
        overlap: false,
        ..PAID
    };
    for (scenario, status, connections, subscription) in [
        (PAID, "ready", 1, 1),
        (free, "ready", 1, 0),
        (unowned, "ownership_required", 0, 0),
        (patching, "patching", 1, 0),
    ] {
        let (result, upstream) = inspect(scenario, |_| {}, Default::default());
        let result = result.unwrap();
        assert_eq!(result["decision"]["status"], status);
        assert_eq!(result["scope"]["generation"], 7);
        assert_eq!(upstream.count("game"), 1, "{status}");
        assert_eq!(upstream.count("connections"), connections, "{status}");
        assert_eq!(upstream.count("subscription"), subscription, "{status}");
    }
}

#[test]
fn playable_premium_launches_still_require_a_confirmed_membership() {
    for (subscription_status, membership, expected) in [
        (404, "ULTIMATE", Err("upstream_error")),
        (500, "ULTIMATE", Err("upstream_error")),
        (200, "FREE", Ok("subscription_required")),
        (200, "ULTIMATE", Ok("ready")),
    ] {
        let scenario = Scenario {
            subscription_status,
            membership,
            ..PAID
        };
        let (result, upstream) = inspect(scenario, |_| {}, Default::default());
        match expected {
            Ok(decision) => assert_eq!(result.unwrap()["decision"]["status"], decision),
            Err(code) => {
                let error = result.unwrap_err();
                assert_eq!(error.code, code);
                let status = subscription_status.to_string();
                assert!(error.message.contains(&status), "{}", error.message);
            }
        }
        assert_eq!(upstream.count("subscription"), 1);
    }
}

#[test]
fn overlapping_reads_keep_the_store_account_error_first() {
    for (connections_status, subscription_status, membership_error) in
        [(500, 503, false), (500, 200, false), (200, 503, true)]
    {
        let scenario = Scenario {
            connections_status,
            subscription_status,
            ..PAID
        };
        let error = inspect(scenario, |_| {}, Default::default()).0.unwrap_err();
        assert_eq!(error.code, "upstream_error");
        assert_eq!(
            error.message.contains("Subscription request failed"),
            membership_error,
            "{}",
            error.message
        );
    }
}

#[test]
fn overlapping_reads_are_fenced_by_account_changes_and_cancellation() {
    let changed = |service: &GfnService| {
        let mut state = service.state.lock().unwrap();
        state.session = Some(auth_fixture("account-b"));
        state.generation += 1;
    };
    let error = inspect(PAID, changed, Default::default()).0.unwrap_err();
    assert_eq!(error.code, "stale_account");

    let requests = Arc::new(crate::requests::Requests::default());
    let permit = requests.admit("inspect", "catalog.launch.inspect").unwrap();
    let cancel = move |_: &GfnService| requests.cancel("inspect");
    let error = inspect(PAID, cancel, permit.token.clone()).0.unwrap_err();
    assert_eq!(error.code, "cancelled");
}

#[test]
fn a_store_account_that_settles_the_launch_does_not_wait_for_the_membership() {
    let slow = Scenario {
        slow_membership: true,
        ..PAID
    };
    let unlinked = Scenario {
        link_required: true,
        ..slow
    };
    let failed = Scenario {
        connections_status: 500,
        ..slow
    };
    for (scenario, expected) in [
        (unlinked, Ok("link_required")),
        (failed, Err("upstream_error")),
    ] {
        let (result, upstream) = inspect(scenario, |_| {}, Default::default());
        assert_eq!(upstream.count("subscription"), 1);
        assert_eq!(upstream.count("membership answered"), 0, "{expected:?}");
        match expected {
            Ok(status) => assert_eq!(result.unwrap()["decision"]["status"], status),
            Err(code) => assert_eq!(result.unwrap_err().code, code),
        }
    }

    // A launch the store account allows still needs the reply.
    let (result, upstream) = inspect(slow, |_| {}, Default::default());
    assert_eq!(result.unwrap()["decision"]["status"], "ready");
    assert_eq!(upstream.count("membership answered"), 1);
}
