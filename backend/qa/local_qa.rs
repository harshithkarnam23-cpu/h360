use super::*;
use hmac::{Hmac, Mac};
use serde_json::{json, Value};
async fn scan(st: &AppState, n: usize, offset: i64, c: &str) -> Value {
    let uid = format!("fixture{n}");
    let slot = Utc::now().timestamp() + offset;
    let mut h =
        Hmac::<sha2::Sha256>::new_from_slice(b"local-qa-qr-only-00000000000000000000000").unwrap();
    h.update(&serde_json::to_vec(&("h360-v2", &uid, "TEST", c, slot)).unwrap());
    let body = json!({"user_id":uid,"counter_id":c,"hostel_id":"TEST","meal_type":if n%2==0{"veg"}else{"nonveg"},"slot":slot,"sig":hex::encode(h.finalize().into_bytes())});
    let mut r = Request::default();
    *r.body_mut() = Body::Text(body.to_string());
    let res = handle_counter_scan(st, r).await.unwrap();
    let mut data: Value = serde_json::from_slice(res.body().as_ref()).unwrap();
    data["http"] = json!(res.status().as_u16());
    data
}
#[tokio::test]
async fn local() {
    use aws_sdk_dynamodb::config::{Credentials, Region};
    let cfg = aws_config::defaults(aws_config::BehaviorVersion::latest())
        .credentials_provider(Credentials::new("test", "test", None, None, "local"))
        .region(Region::new("ap-south-1"))
        .endpoint_url("http://127.0.0.1:18765")
        .load()
        .await;
    let st = AppState {
        ddb: aws_sdk_dynamodb::Client::new(&cfg),
        s3: aws_sdk_s3::Client::new(&cfg),
        cf: aws_sdk_cloudfront::Client::new(&cfg),
        table_name: "users".into(),
        counters_table: "counters".into(),
        scans_table: "scans".into(),
        bucket_name: "mock".into(),
        reports_bucket: "mock".into(),
        object_prefix: String::new(),
        distribution_id: None,
        admin_secret: None,
    };
    assert_eq!(scan(&st, 0, -40, "open").await["status"], "INVALID_QR");
    assert_eq!(scan(&st, 0, 0, "closed").await["status"], "CLOSED");
    async fn post(st: &AppState, path: &str, role: &str, user: &str, body: Value) -> Value {
        let mut r = Request::default();
        *r.uri_mut() = path.parse().unwrap();
        *r.method_mut() = "POST".parse().unwrap();
        *r.body_mut() = Body::Text(body.to_string());
        r.headers_mut().insert(
            "authorization",
            format!("Bearer {}", security::mint(user, "TEST", role).unwrap())
                .parse()
                .unwrap(),
        );
        let res = router(st.clone(), r).await.unwrap();
        let mut data: Value = serde_json::from_slice(res.body().as_ref()).unwrap();
        data["http"] = json!(res.status().as_u16());
        data
    }
    let issued = post(
        &st,
        "/student/issue",
        "student",
        "fixture0",
        json!({"counter_id":"open"}),
    )
    .await;
    assert_eq!(issued["http"], 200);
    let payload = |actor: &str| json!({"user_id":"fixture0","hostel_id":"TEST","counter_id":"open","scanned_by":actor,"meal_type":"veg","slot":issued["slot"],"sig":issued["sig"]});
    let url = "/admin/counter/scan";
    assert_eq!(
        post(&st, url, "student", "fixture0", payload("fixture0")).await["http"],
        403
    );
    let (a, b) = tokio::join!(
        post(&st, url, "counter", "one", payload("one")),
        post(&st, url, "counter", "two", payload("two"))
    );
    assert_eq!(
        post(
            &st,
            "/student/issue",
            "student",
            "fixture0",
            json!({"counter_id":"open"})
        )
        .await["http"],
        409
    );
    println!(
        "Race {} {} / {} {}",
        a["status"], a["color"], b["status"], b["color"]
    );
    assert_eq!(
        a.get("scanned_at").is_some() as u8 + b.get("scanned_at").is_some() as u8,
        1
    );
    let loser = if a["http"] == 409 { &a } else { &b };
    assert_eq!(loser["status"], "ALREADY_SCANNED");
    assert_eq!(loser["color"], "RED");
    assert_eq!(loser["http"], 409);
    for age in [1, 30, 60, 120, 121] {
        let r = scan(&st, 0, 0, "open").await;
        assert_eq!(r["http"], 409);
        assert_eq!(r["status"], "ALREADY_SCANNED");
        assert_eq!(r["color"], "RED");
        println!("age={age} elapsed={} {}", r["elapsed_seconds"], r["status"]);
        assert!(r["elapsed_seconds"].as_i64().unwrap().abs_diff(age) <= 2);
    }
    let mut jobs = vec![];
    for _ in 0..100 {
        let s = st.clone();
        jobs.push(tokio::spawn(
            async move { scan(&s, 18001, 0, "open").await },
        ));
    }
    let mut winners = 0;
    for j in jobs {
        let r = j.await.unwrap();
        if r["http"] == 200 {
            assert_eq!(r["status"], "VERIFIED");
            assert_eq!(r["color"], "ORANGE");
            winners += 1;
        } else {
            assert_eq!(r["http"], 409);
            assert_eq!(r["status"], "ALREADY_SCANNED");
            assert_eq!(r["color"], "RED");
        }
    }
    assert_eq!(winners, 1);
    println!("100-way race winners={winners}");
    let mut start = 1;
    for (count, parallel) in [(100, 5), (900, 20), (5000, 50), (12000, 100)] {
        let mut times = Vec::new();
        let mut errors = 0;
        let t = std::time::Instant::now();
        for base in (start..start + count).step_by(parallel) {
            let mut tasks = vec![];
            for n in base..base + parallel {
                let s = st.clone();
                tasks.push(tokio::spawn(async move {
                    let time = std::time::Instant::now();
                    let result = scan(&s, n, 0, "open").await;
                    (time.elapsed().as_micros(), result)
                }));
            }
            for task in tasks {
                let (lat, r) = task.await.unwrap();
                times.push(lat);
                if r["status"] != "VERIFIED" || r["scanned_at"].is_null() {
                    errors += 1;
                }
            }
        }
        times.sort();
        println!(
            "count={count} parallel={parallel} elapsed={:?} p95_us={} p99_us={} errors={errors}",
            t.elapsed(),
            times[count * 95 / 100],
            times[count * 99 / 100]
        );
        start += count;
        assert_eq!(errors, 0);
    }
    assert_ne!(
        a["status"] == "VERIFIED" && b["status"] == "VERIFIED",
        true,
        "two successful indicators"
    );
}
