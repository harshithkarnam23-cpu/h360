use aws_sdk_cloudfront::types::{InvalidationBatch, Paths};
use aws_sdk_dynamodb::types::AttributeValue;
use aws_sdk_s3::presigning::PresigningConfig;
use aws_sdk_s3::primitives::ByteStream;
use chrono::Utc;
use lambda_http::{run, service_fn, Body, Error, Request, RequestExt, Response};
use rust_xlsxwriter::{Color, Format, Workbook};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};
use std::env;
use std::time::Duration;
use uuid::Uuid;

#[derive(Clone)]
struct AppState {
    ddb: aws_sdk_dynamodb::Client,
    s3: aws_sdk_s3::Client,
    cf: aws_sdk_cloudfront::Client,
    table_name: String,
    counters_table: String,
    scans_table: String,
    bucket_name: String,
    reports_bucket: String,
    object_prefix: String,
    distribution_id: Option<String>,
    admin_secret: Option<String>,
}

#[derive(Deserialize)]
struct MenuUpdateRequest {
    hostel_id: String,
    /// "permanent" (Option A -> weekly#<weekday>) or "override" (Option B -> override#<YYYY-MM-DD>)
    #[serde(default = "default_mode")]
    mode: String,
    /// Required when mode == "permanent" (e.g. "monday".."sunday")
    weekday: Option<String>,
    /// Required when mode == "override" (e.g. "2026-12-21")
    date: Option<String>,
    meal: String,
    items: Vec<String>,
    time: Option<String>,
    updated_by: Option<String>,
}

fn default_mode() -> String {
    "permanent".to_string()
}

#[derive(Deserialize)]
struct NoticeRequest {
    #[serde(default = "default_scope")]
    hostel_id: String,
    title: String,
    #[serde(default)]
    message: String,
    #[serde(default = "default_priority")]
    priority: String,
    created_by: Option<String>,
    expires_at: Option<String>,
    image_url: Option<String>,
    image_base64: Option<String>,
    image_ext: Option<String>,
}

fn default_scope() -> String {
    "ALL".to_string()
}

fn default_priority() -> String {
    "normal".to_string()
}

#[derive(Serialize)]
struct MenuEntry {
    meal: String,
    items: Vec<String>,
    time: Option<String>,
    updated_by: String,
    updated_at: String,
}

#[derive(Serialize)]
struct HostelMenuBundle {
    weekly: HashMap<String, HashMap<String, MenuEntry>>,
    overrides: HashMap<String, HashMap<String, MenuEntry>>,
}

#[derive(Serialize)]
struct MenuJson {
    updated_at: String,
    hostel_id: String,
    #[serde(flatten)]
    bundle: HostelMenuBundle,
}

#[derive(Serialize)]
struct NoticeItem {
    id: String,
    hostel_id: String,
    title: String,
    message: String,
    priority: String,
    created_by: String,
    created_at: String,
    expires_at: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    image_url: Option<String>,
}

#[derive(Serialize)]
struct NoticesJson {
    updated_at: String,
    notices: Vec<NoticeItem>,
}

fn json_response(status: u16, body: serde_json::Value) -> Result<Response<Body>, Error> {
    Ok(Response::builder()
        .status(status)
        .header("content-type", "application/json")
        .body(Body::Text(body.to_string()))?)
}

fn check_admin_header(req: &Request, expected: &Option<String>) -> bool {
    match expected {
        None => true,
        Some(secret) if secret.is_empty() => true,
        Some(secret) => req
            .headers()
            .get("x-admin-secret")
            .and_then(|v| v.to_str().ok())
            .map(|v| v == secret)
            .unwrap_or(false),
    }
}

async fn send_fcm_topic_message(
    hostel_id: &str,
    event: &str,
    notif_title: Option<&str>,
    notif_body: Option<&str>,
) {
    send_event(hostel_id, event, notif_title, notif_body, None).await;
}

async fn send_event(
    hostel_id: &str,
    event: &str,
    notif_title: Option<&str>,
    notif_body: Option<&str>,
    snapshot: Option<&str>,
) {
    let Ok(project_id) = env::var("FIREBASE_PROJECT_ID") else {
        return;
    };
    let Ok(client_email) = env::var("FIREBASE_CLIENT_EMAIL") else {
        return;
    };
    let Ok(raw_key) = env::var("FIREBASE_PRIVATE_KEY") else {
        return;
    };
    let private_key = raw_key.replace("\\n", "\n");
    if project_id.is_empty() || client_email.is_empty() || private_key.is_empty() {
        return;
    }

    let now = Utc::now().timestamp();

    static HTTP_CLIENT: std::sync::OnceLock<reqwest::Client> = std::sync::OnceLock::new();
    static FCM_TOKEN_CACHE: std::sync::OnceLock<tokio::sync::Mutex<Option<(String, i64)>>> =
        std::sync::OnceLock::new();

    let client = HTTP_CLIENT.get_or_init(reqwest::Client::new);
    let cache = FCM_TOKEN_CACHE.get_or_init(|| tokio::sync::Mutex::new(None));

    let access_token = {
        let guard = cache.lock().await;
        if let Some((tok, exp)) = guard.as_ref() {
            if now < *exp {
                tok.clone()
            } else {
                String::new()
            }
        } else {
            String::new()
        }
    };

    let access_token = if !access_token.is_empty() {
        access_token
    } else {
        #[derive(Serialize)]
        struct Claims<'a> {
            iss: &'a str,
            scope: &'a str,
            aud: &'a str,
            iat: i64,
            exp: i64,
        }

        let claims = Claims {
            iss: &client_email,
            scope: "https://www.googleapis.com/auth/firebase.messaging",
            aud: "https://oauth2.googleapis.com/token",
            iat: now,
            exp: now + 3600,
        };

        let Ok(encoding_key) = jsonwebtoken::EncodingKey::from_rsa_pem(private_key.as_bytes())
        else {
            return;
        };
        let Ok(jwt) = jsonwebtoken::encode(
            &jsonwebtoken::Header::new(jsonwebtoken::Algorithm::RS256),
            &claims,
            &encoding_key,
        ) else {
            return;
        };

        let Ok(token_resp) = client
            .post("https://oauth2.googleapis.com/token")
            .timeout(std::time::Duration::from_secs(3))
            .form(&[
                ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
                ("assertion", &jwt),
            ])
            .send()
            .await
        else {
            return;
        };
        let Ok(token_json) = token_resp.json::<serde_json::Value>().await else {
            return;
        };
        let Some(tok) = token_json.get("access_token").and_then(|v| v.as_str()) else {
            return;
        };
        let tok_owned = tok.to_string();
        let mut guard = cache.lock().await;
        *guard = Some((tok_owned.clone(), now + 3300)); // Cache for 55 minutes
        tok_owned
    };

    let topic = format!("hostel_{hostel_id}");
    let url = format!("https://fcm.googleapis.com/v1/projects/{project_id}/messages:send");
    let mut message = serde_json::json!({
        "topic": topic,
        "data": {
            "event": event,
            "hostel_id": hostel_id,
            "ts": now.to_string()
        },
        "android": {
            "priority": "high"
        }
    });
    if let Some(status) = snapshot {
        message["data"]["counter_snapshot"] = serde_json::json!(status);
        message["android"]["ttl"] = serde_json::json!("30s");
    }
    if let (Some(title), Some(body_text)) = (notif_title, notif_body) {
        message["notification"] = serde_json::json!({
            "title": title,
            "body": body_text
        });
        message["android"]["notification"] = serde_json::json!({
            "channel_id": "hostel_notices_channel",
            "notification_priority": "PRIORITY_MAX",
            "default_sound": true,
            "default_vibrate_timings": true
        });
    }
    let body = serde_json::json!({ "message": message });

    let _ = client
        .post(url)
        .timeout(std::time::Duration::from_secs(2))
        .bearer_auth(access_token)
        .json(&body)
        .send()
        .await;
}

async fn invalidate_cloudfront(state: &AppState, path: &str) {
    let Some(dist_id) = state.distribution_id.as_deref() else {
        return;
    };
    if dist_id.is_empty() {
        return;
    }
    let paths = Paths::builder().quantity(1).items(path).build();
    if let Ok(paths) = paths {
        let batch = InvalidationBatch::builder()
            .paths(paths)
            .caller_reference(Uuid::new_v4().to_string())
            .build();
        if let Ok(batch) = batch {
            let _ = state
                .cf
                .create_invalidation()
                .distribution_id(dist_id)
                .invalidation_batch(batch)
                .send()
                .await;
        }
    }
}

fn attr_str(item: &HashMap<String, AttributeValue>, key: &str) -> String {
    item.get(key)
        .and_then(|v| v.as_s().ok())
        .cloned()
        .unwrap_or_default()
}

async fn handle_menu_update(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    if !check_admin_header(&req, &state.admin_secret) {
        return json_response(403, serde_json::json!({ "error": "Unauthorized" }));
    }

    let payload: MenuUpdateRequest = match parse_json_body(req.body()) {
        Ok(p) => p,
        Err(resp) => return Ok(resp),
    };

    let local_day = Utc::now() + chrono::Duration::minutes(330);
    let now = Utc::now().to_rfc3339();
    let pk = format!("MENU#{}", payload.hostel_id);
    let meal_lc = payload.meal.to_lowercase();
    let updated_by = payload.updated_by.unwrap_or_else(|| "admin".to_string());
    let items_json = serde_json::to_string(&payload.items)?;

    let sk = match payload.mode.to_lowercase().as_str() {
        "permanent" => {
            let wd = payload
                .weekday
                .as_deref()
                .unwrap_or("monday")
                .to_lowercase();
            format!("weekly#{wd}#{meal_lc}")
        }
        "override" => {
            let dt = payload
                .date
                .clone()
                .unwrap_or_else(|| local_day.format("%Y-%m-%d").to_string());
            format!("override#{dt}#{meal_lc}")
        }
        _ => {
            return json_response(
                400,
                serde_json::json!({ "error": "mode must be 'permanent' or 'override'" }),
            );
        }
    };

    // 1. Save in DynamoDB mess_menu (keeps both weekly# and override# items)
    let mut put = state
        .ddb
        .put_item()
        .table_name(&state.table_name)
        .item("pk", AttributeValue::S(pk.clone()))
        .item("sk", AttributeValue::S(sk.clone()))
        .item("hostel_id", AttributeValue::S(payload.hostel_id.clone()))
        .item("mode", AttributeValue::S(payload.mode.to_lowercase()))
        .item("meal", AttributeValue::S(meal_lc.clone()))
        .item("items", AttributeValue::S(items_json))
        .item("updated_by", AttributeValue::S(updated_by))
        .item("updated_at", AttributeValue::S(now.clone()));
    if let Some(t) = payload.time.as_deref() {
        if !t.trim().is_empty() {
            put = put.item("time", AttributeValue::S(t.trim().to_string()));
        }
    }
    put.send().await?;

    // If saving a permanent menu change, clear any stale override for today's meal
    if payload.mode.eq_ignore_ascii_case("permanent")
        && payload
            .weekday
            .as_deref()
            .is_some_and(|day| day.eq_ignore_ascii_case(&local_day.format("%A").to_string()))
    {
        let today = local_day.format("%Y-%m-%d").to_string();
        let override_sk = format!("override#{today}#{meal_lc}");
        state
            .ddb
            .delete_item()
            .table_name(&state.table_name)
            .key("pk", AttributeValue::S(pk.clone()))
            .key("sk", AttributeValue::S(override_sk))
            .send()
            .await?;
    }

    // 2. Rebuild complete menu.json (all weekly# + today's override# items)
    let mut queried = state
        .ddb
        .query()
        .consistent_read(true)
        .table_name(&state.table_name)
        .key_condition_expression("pk = :pk")
        .expression_attribute_values(":pk", AttributeValue::S(pk))
        .into_paginator()
        .items()
        .send();

    let mut weekly: HashMap<String, HashMap<String, MenuEntry>> = HashMap::new();
    let mut overrides: HashMap<String, HashMap<String, MenuEntry>> = HashMap::new();

    let today = local_day.format("%Y-%m-%d").to_string();
    while let Some(next) = queried.next().await {
        let row = &next?;
        let row_sk = attr_str(row, "sk");
        let items: Vec<String> = serde_json::from_str(&attr_str(row, "items")).unwrap_or_default();
        let entry = MenuEntry {
            meal: attr_str(row, "meal"),
            items,
            time: row.get("time").and_then(|v| v.as_s().ok()).cloned(),
            updated_by: attr_str(row, "updated_by"),
            updated_at: attr_str(row, "updated_at"),
        };

        let parts: Vec<&str> = row_sk.split('#').collect();
        if parts.len() >= 3 && parts[0] == "weekly" {
            weekly
                .entry(parts[1].to_string())
                .or_default()
                .insert(parts[2].to_string(), entry);
        } else if parts.len() >= 3 && parts[0] == "override" && parts[1] == today {
            overrides
                .entry(parts[1].to_string())
                .or_default()
                .insert(parts[2].to_string(), entry);
        }
    }

    let menu_json = MenuJson {
        updated_at: now.clone(),
        hostel_id: payload.hostel_id.clone(),
        bundle: HostelMenuBundle { weekly, overrides },
    };

    state
        .s3
        .put_object()
        .bucket(&state.bucket_name)
        .key(format!("{}menu.json", state.object_prefix))
        .content_type("application/json")
        .cache_control("public, max-age=3")
        .body(ByteStream::from(serde_json::to_vec(&menu_json)?))
        .send()
        .await?;

    // 3. Invalidate CloudFront cache & send push notification in parallel
    let menu_note = format!(
        "{} menu has been updated ({}).",
        meal_lc.to_uppercase(),
        sk.replace('#', " · ")
    );
    tokio::join!(
        invalidate_cloudfront(state, "/menu.json"),
        send_fcm_topic_message(
            &payload.hostel_id,
            "menu_updated",
            Some("Menu Updated"),
            Some(&menu_note),
        ),
    );

    json_response(
        200,
        serde_json::json!({
            "ok": true,
            "sk": sk,
            "updated_at": now,
            "s3_key": "menu.json"
        }),
    )
}

async fn handle_notice_create(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    if !check_admin_header(&req, &state.admin_secret) {
        return json_response(403, serde_json::json!({ "error": "Unauthorized" }));
    }

    let payload: NoticeRequest = match parse_json_body(req.body()) {
        Ok(p) => p,
        Err(resp) => return Ok(resp),
    };

    let now = Utc::now().to_rfc3339();
    let id = Uuid::new_v4().to_string();
    let pk = format!("NOTICE#{}", payload.hostel_id);
    let sk = "ACTIVE".to_string();
    let created_by = payload.created_by.unwrap_or_else(|| "admin".to_string());

    // Optional photo upload to S3
    let mut final_image_url = payload.image_url.clone().filter(|s| !s.trim().is_empty());
    if let Some(b64) = payload.image_base64.as_deref().filter(|s| !s.trim().is_empty()) {
        use base64::Engine as _;
        let bytes = base64::engine::general_purpose::STANDARD
            .decode(b64.trim())
            .map_err(|e| lambda_http::Error::from(format!("Invalid image_base64: {e}")))?;
        let ext = match payload.image_ext.as_deref().unwrap_or("jpg").to_lowercase().as_str() {
            "png" => "png",
            "webp" => "webp",
            _ => "jpg",
        };
        let content_type = match ext {
            "png" => "image/png",
            "webp" => "image/webp",
            _ => "image/jpeg",
        };
        let img_key = format!("{}notices/{}.{}", state.object_prefix, id, ext);
        state
            .s3
            .put_object()
            .bucket(&state.bucket_name)
            .key(&img_key)
            .content_type(content_type)
            .cache_control("public, max-age=86400")
            .body(ByteStream::from(bytes))
            .send()
            .await?;
        let public_base = std::env::var("PUBLIC_CDN_BASE")
            .unwrap_or_else(|_| format!("https://{}.s3.amazonaws.com", state.bucket_name));
        final_image_url = Some(format!("{}/{}", public_base.trim_end_matches('/'), img_key));
    }

    // 1. Replace single ACTIVE notice in DynamoDB mess_menu (no history bloat)
    let mut put = state
        .ddb
        .put_item()
        .table_name(&state.table_name)
        .item("pk", AttributeValue::S(pk))
        .item("sk", AttributeValue::S(sk))
        .item("id", AttributeValue::S(id.clone()))
        .item("hostel_id", AttributeValue::S(payload.hostel_id.clone()))
        .item("title", AttributeValue::S(payload.title.clone()))
        .item("message", AttributeValue::S(payload.message.clone()))
        .item("priority", AttributeValue::S(payload.priority.clone()))
        .item("created_by", AttributeValue::S(created_by.clone()))
        .item("created_at", AttributeValue::S(now.clone()));

    if let Some(exp) = &payload.expires_at {
        put = put.item("expires_at", AttributeValue::S(exp.clone()));
    }
    if let Some(url) = &final_image_url {
        put = put.item("image_url", AttributeValue::S(url.clone()));
    }
    put.send().await?;

    // 2. Write only this single active notice to notices.json
    let active_item = NoticeItem {
        id: id.clone(),
        hostel_id: payload.hostel_id.clone(),
        title: payload.title.clone(),
        message: payload.message.clone(),
        priority: payload.priority.clone(),
        created_by,
        created_at: now.clone(),
        expires_at: payload.expires_at.clone(),
        image_url: final_image_url.clone(),
    };
    let notices_json = NoticesJson {
        updated_at: now.clone(),
        notices: vec![active_item],
    };

    state
        .s3
        .put_object()
        .bucket(&state.bucket_name)
        .key(format!("{}notices.json", state.object_prefix))
        .content_type("application/json")
        .cache_control("public, max-age=10")
        .body(ByteStream::from(serde_json::to_vec(&notices_json)?))
        .send()
        .await?;

    // 3. Invalidate CloudFront cache & send push notification via FCM topic
    invalidate_cloudfront(state, "/notices.json").await;
    let push_body = if !payload.message.trim().is_empty() {
        payload.message.as_str()
    } else if final_image_url.is_some() {
        "Photo notice posted"
    } else {
        "New notice available"
    };
    send_fcm_topic_message(
        &payload.hostel_id,
        "notice_updated",
        Some(&payload.title),
        Some(push_body),
    )
    .await;

    json_response(
        200,
        serde_json::json!({
            "ok": true,
            "id": id,
            "created_at": now,
            "image_url": final_image_url,
            "s3_key": "notices.json"
        }),
    )
}

async fn handle_notice_delete(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    if !check_admin_header(&req, &state.admin_secret) {
        return json_response(403, serde_json::json!({ "error": "Unauthorized" }));
    }
    let hostel_id = match req.body() {
        Body::Text(t) => serde_json::from_str::<serde_json::Value>(t)
            .ok()
            .and_then(|v| v.get("hostel_id").and_then(|h| h.as_str()).map(String::from))
            .unwrap_or_else(default_scope),
        _ => default_scope(),
    };
    let pk = format!("NOTICE#{}", hostel_id);
    let _ = state
        .ddb
        .delete_item()
        .table_name(&state.table_name)
        .key("pk", AttributeValue::S(pk))
        .key("sk", AttributeValue::S("ACTIVE".to_string()))
        .send()
        .await;

    let now = Utc::now().to_rfc3339();
    let empty_json = NoticesJson {
        updated_at: now.clone(),
        notices: Vec::new(),
    };
    state
        .s3
        .put_object()
        .bucket(&state.bucket_name)
        .key(format!("{}notices.json", state.object_prefix))
        .content_type("application/json")
        .cache_control("public, max-age=10")
        .body(ByteStream::from(serde_json::to_vec(&empty_json)?))
        .send()
        .await?;
    invalidate_cloudfront(state, "/notices.json").await;
    send_fcm_topic_message(&hostel_id, "notice_updated", None, None).await;
    json_response(200, serde_json::json!({ "ok": true, "deleted_at": now }))
}

#[derive(Deserialize)]
struct CounterStartRequest {
    hostel_id: String,
    meal: String,
    started_by: Option<String>,
}

#[derive(Deserialize)]
struct CounterScanRequest {
    counter_id: String,
    hostel_id: String,
    user_id: String,
    /// "veg" or "nonveg"
    meal_type: String,
    scanned_by: Option<String>,
    slot: Option<i64>,
    sig: Option<String>,
}

#[derive(Deserialize)]
struct CounterCloseRequest {
    counter_id: String,
    hostel_id: String,
    closed_by: Option<String>,
}

async fn active_counter(state: &AppState, hostel: &str) -> Result<serde_json::Value, Error> {
    let result = state
        .ddb
        .get_item()
        .table_name(&state.counters_table)
        .key("pk", AttributeValue::S(format!("HOSTEL#{hostel}")))
        .key("sk", AttributeValue::S("ACTIVE".into()))
        .consistent_read(true)
        .send()
        .await?;
    let Some(row) = result.item() else {
        return Ok(serde_json::Value::Null);
    };
    Ok(serde_json::json!({
        "hostel_id":hostel,"counter_id":attr_str(row,"counter_id"),
        "meal":attr_str(row,"meal"),"status":attr_str(row,"status").to_lowercase(),
        "updated_at":attr_str(row,"updated_at")
    }))
}

// The transaction updates the current session and history together. A stale
// close cannot mutate a newer session, even with two admin devices.
async fn change_session(
    state: &AppState,
    hostel: &str,
    id: &str,
    meal: &str,
    at: &str,
    history: aws_sdk_dynamodb::types::TransactWriteItem,
) -> Result<bool, Error> {
    use aws_sdk_dynamodb::types::{Put, TransactWriteItem};
    let opening = !meal.is_empty();
    let mut active = Put::builder()
        .table_name(&state.counters_table)
        .item("pk", AttributeValue::S(format!("HOSTEL#{hostel}")))
        .item("sk", AttributeValue::S("ACTIVE".into()))
        .item("counter_id", AttributeValue::S(id.into()))
        .item("hostel_id", AttributeValue::S(hostel.into()))
        .item("meal", AttributeValue::S(meal.into()))
        .item("updated_at", AttributeValue::S(at.into()))
        .item(
            "status",
            AttributeValue::S(if opening {
                "OPEN".into()
            } else {
                "CLOSED".into()
            }),
        );
    active = if opening {
        active
            .condition_expression("attribute_not_exists(pk) OR #s = :closed")
            .expression_attribute_names("#s", "status")
            .expression_attribute_values(":closed", AttributeValue::S("CLOSED".into()))
    } else {
        active
            .condition_expression("counter_id = :id AND #s = :open")
            .expression_attribute_names("#s", "status")
            .expression_attribute_values(":open", AttributeValue::S("OPEN".into()))
            .expression_attribute_values(":id", AttributeValue::S(id.into()))
    };
    let result = state
        .ddb
        .transact_write_items()
        .transact_items(TransactWriteItem::builder().put(active.build()?).build())
        .transact_items(history)
        .send()
        .await;
    match result {
        Ok(_) => Ok(true),
        Err(e)
            if e.as_service_error()
                .is_some_and(|x| x.is_transaction_canceled_exception()) =>
        {
            Ok(false)
        }
        Err(e) => Err(e.into()),
    }
}

async fn write_meal_status(
    state: &AppState,
    hostel_id: &str,
    counter_id: &str,
    meal: &str,
    status: &str,
    updated_at: &str,
) -> Result<(), Error> {
    let body = serde_json::json!({
        "updated_at": updated_at,
        "hostel_id": hostel_id,
        "counter_id": counter_id,
        "meal": meal,
        "status": status
    });
    // Guard publication against a slower prior transition finishing last.
    let key = format!("{}meal_status.json", state.object_prefix);
    let mut published = false;
    for _ in 0..3 {
        let head = state
            .s3
            .head_object()
            .bucket(&state.bucket_name)
            .key(&key)
            .send()
            .await;
        let mut put = state
            .s3
            .put_object()
            .bucket(&state.bucket_name)
            .key(&key)
            .content_type("application/json")
            .cache_control("public, max-age=3")
            .body(ByteStream::from(serde_json::to_vec(&body)?));
        put = match head {
            Ok(old) => put.set_if_match(old.e_tag),
            Err(err)
                if err
                    .raw_response()
                    .is_some_and(|r| matches!(r.status().as_u16(), 403 | 404)) =>
            {
                put.if_none_match("*")
            }
            Err(err) => return Err(err.into()),
        };
        let current = active_counter(state, hostel_id).await?;
        if current != body {
            return Ok(());
        }
        match put.send().await {
            Ok(_) => {
                published = true;
                break;
            }
            Err(err)
                if err
                    .raw_response()
                    .is_some_and(|r| matches!(r.status().as_u16(), 409 | 412)) =>
            {
                continue
            }
            Err(err) => return Err(err.into()),
        }
    }
    if !published {
        return Err("Counter publication conflict".into());
    }
    let snapshot = body.to_string();
    let notify = async {
        if status == "open" {
            let meal_upper = if meal.is_empty() {
                "Mess".to_string()
            } else {
                meal.to_uppercase()
            };
            let body_msg = format!("{meal_upper} counter is now open. Generate your QR token!");
            send_event(
                hostel_id,
                "status_updated",
                Some("Mess Counter Open"),
                Some(&body_msg),
                Some(&snapshot),
            )
            .await;
        } else {
            send_event(hostel_id, "status_updated", None, None, Some(&snapshot)).await;
        }
    };
    tokio::join!(invalidate_cloudfront(state, "/meal_status.json"), notify);
    Ok(())
}

async fn handle_counter_start(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    if !check_admin_header(&req, &state.admin_secret) {
        return json_response(403, serde_json::json!({ "error": "Unauthorized" }));
    }

    let payload: CounterStartRequest = match parse_json_body(req.body()) {
        Ok(p) => p,
        Err(resp) => return Ok(resp),
    };

    // A distribution serves one hostel. Isolated test deployments use their own prefix.
    if state.object_prefix.is_empty() && payload.hostel_id != "SRM_IST_MAIN" {
        return json_response(400, serde_json::json!({"error":"Unknown hostel"}));
    }
    let now = Utc::now();
    let now_str = now.to_rfc3339();
    let date = (now + chrono::Duration::minutes(330))
        .format("%Y-%m-%d")
        .to_string();
    let meal_lc = payload.meal.to_lowercase();
    let counter_id = format!("{}_{}_{}", date, meal_lc, &Uuid::new_v4().to_string()[..8]);
    let started_by = payload
        .started_by
        .unwrap_or_else(|| "mess_admin".to_string());

    if !matches!(
        meal_lc.as_str(),
        "breakfast" | "lunch" | "snacks" | "dinner"
    ) {
        return json_response(400, serde_json::json!({"error":"Invalid meal"}));
    }
    use aws_sdk_dynamodb::types::{Put, TransactWriteItem};
    let history = Put::builder()
        .condition_expression("attribute_not_exists(pk)")
        .table_name(&state.counters_table)
        .item(
            "pk",
            AttributeValue::S(format!("HOSTEL#{}", payload.hostel_id)),
        )
        .item("sk", AttributeValue::S(format!("COUNTER#{counter_id}")))
        .item("counter_id", AttributeValue::S(counter_id.clone()))
        .item("hostel_id", AttributeValue::S(payload.hostel_id.clone()))
        .item("meal", AttributeValue::S(meal_lc.clone()))
        .item("status", AttributeValue::S("OPEN".to_string()))
        .item("started_by", AttributeValue::S(started_by))
        .item("started_at", AttributeValue::S(now_str.clone()))
        .build()?;
    if !change_session(
        state,
        &payload.hostel_id,
        &counter_id,
        &meal_lc,
        &now_str,
        TransactWriteItem::builder().put(history).build(),
    )
    .await?
    {
        let current = active_counter(state, &payload.hostel_id).await?;
        return json_response(
            409,
            serde_json::json!({"error":"Counter already open or changing. Check the current session.","counter":current}),
        );
    }

    write_meal_status(
        state,
        &payload.hostel_id,
        &counter_id,
        &meal_lc,
        "open",
        &now_str,
    )
    .await?;

    json_response(
        200,
        serde_json::json!({
            "ok": true,
            "counter_id": counter_id,
            "status": "OPEN",
            "meal": meal_lc,
            "started_at": now_str
        }),
    )
}

fn sign_qr_slot(
    user_id: &str,
    hostel_id: &str,
    counter_id: &str,
    slot: i64,
    secret: &str,
) -> Result<String, Error> {
    use hmac::{Hmac, Mac};
    use sha2::Sha256;
    let msg = format!("{user_id}|{hostel_id}|{counter_id}|{slot}");
    let mut mac = Hmac::<Sha256>::new_from_slice(secret.as_bytes())
        .map_err(|e| lambda_http::Error::from(format!("HMAC error: {e}")))?;
    mac.update(msg.as_bytes());
    let expected_full = hex::encode(mac.finalize().into_bytes());
    Ok(expected_full[..16].to_string())
}

async fn handle_counter_scan(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    let payload: CounterScanRequest = match parse_json_body(req.body()) {
        Ok(p) => p,
        Err(resp) => return Ok(resp),
    };

    let meal_type = payload.meal_type.to_lowercase();
    if meal_type != "veg" && meal_type != "nonveg" {
        return json_response(
            400,
            serde_json::json!({ "color": "RED", "status": "INVALID", "message": "meal_type must be 'veg' or 'nonveg'" }),
        );
    }

    if payload.slot.is_none() || payload.sig.is_none() || payload.user_id.trim().is_empty() {
        return json_response(
            403,
            serde_json::json!({"color":"RED","status":"INVALID_QR","message":"A live token is required"}),
        );
    }
    if let (Some(slot), Some(sig)) = (payload.slot, payload.sig.as_deref()) {
        let current_slot = Utc::now().timestamp() / 30;
        if current_slot.abs_diff(slot) > 1 {
            return json_response(
                403,
                serde_json::json!({ "color": "RED", "status": "QR_EXPIRED", "message": "QR expired (>30s)" }),
            );
        }
        let secret = env::var("QR_HMAC_SECRET")?;
        if secret.is_empty() {
            return Err("Missing QR_HMAC_SECRET".into());
        }
        let expected = sign_qr_slot(
            &payload.user_id,
            &payload.hostel_id,
            &payload.counter_id,
            slot,
            &secret,
        )?;
        if sig != expected {
            return json_response(
                403,
                serde_json::json!({ "color": "RED", "status": "INVALID_QR", "message": "Invalid QR signature" }),
            );
        }
    }

    // One atomic write checks that serving has not ended and preserves the
    // first meal choice even when two devices scan the same token.
    use aws_sdk_dynamodb::types::{ConditionCheck, Put, TransactWriteItem};
    let now = Utc::now();
    let now_ts = now.timestamp();
    let now_str = now.to_rfc3339();
    let uid_for_fcm = payload.user_id.clone();
    let scan_pk = payload.counter_id.clone();
    let scan_sk = payload.user_id.clone();
    let open = ConditionCheck::builder()
        .table_name(&state.counters_table)
        .key(
            "pk",
            AttributeValue::S(format!("HOSTEL#{}", payload.hostel_id)),
        )
        .key("sk", AttributeValue::S("ACTIVE".into()))
        .condition_expression("#s = :open AND counter_id = :id")
        .expression_attribute_values(":id", AttributeValue::S(payload.counter_id.clone()))
        .expression_attribute_names("#s", "status")
        .expression_attribute_values(":open", AttributeValue::S("OPEN".into()))
        .build()?;
    let record = Put::builder()
        .condition_expression("attribute_not_exists(pk)")
        .table_name(&state.scans_table)
        .item("pk", AttributeValue::S(scan_pk.clone()))
        .item("sk", AttributeValue::S(scan_sk.clone()))
        .item("user_id", AttributeValue::S(payload.user_id))
        .item("hostel_id", AttributeValue::S(payload.hostel_id))
        .item("meal_type", AttributeValue::S(meal_type.clone()))
        .item(
            "scanned_by",
            AttributeValue::S(payload.scanned_by.unwrap_or_else(|| "scanner".into())),
        )
        .item("scanned_at", AttributeValue::S(now_str.clone()))
        .item("scanned_epoch", AttributeValue::N(now_ts.to_string()))
        .build()?;
    if let Err(error) = state
        .ddb
        .transact_write_items()
        .transact_items(TransactWriteItem::builder().condition_check(open).build())
        .transact_items(TransactWriteItem::builder().put(record).build())
        .send()
        .await
    {
        if let Some(aws_sdk_dynamodb::operation::transact_write_items::TransactWriteItemsError::TransactionCanceledException(cancel)) = error.as_service_error() {
            if cancel.cancellation_reasons().first().and_then(|r| r.code()) == Some("ConditionalCheckFailed") {
                return json_response(403, serde_json::json!({"color":"RED","status":"CLOSED","message":"Counter is closed or unavailable"}));
            }
        } else {
            return Err(error.into());
        }
        let existing = state
            .ddb
            .get_item()
            .table_name(&state.scans_table)
            .key("pk", AttributeValue::S(scan_pk))
            .key("sk", AttributeValue::S(scan_sk))
            .consistent_read(true)
            .send()
            .await?;
        if let Some(prev) = existing.item() {
            let prev_ts: i64 = prev
                .get("scanned_epoch")
                .and_then(|v| v.as_n().ok())
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
            let prev_meal = attr_str(prev, "meal_type");
            let elapsed = (now_ts - prev_ts).max(0);
            let mins = elapsed / 60;
            let secs = elapsed % 60;

            if elapsed <= 120 {
                let color = if prev_meal == "veg" {
                    "GREEN"
                } else {
                    "ORANGE"
                };
                return json_response(
                    200,
                    serde_json::json!({
                        "color": color,
                        "status": "VERIFIED",
                        "meal_type": prev_meal,
                        "message": format!("{} — Verified · {}m {}s ago", prev_meal.to_uppercase(), mins, secs),
                        "elapsed_seconds": elapsed
                    }),
                );
            }

            return json_response(
                200,
                serde_json::json!({
                    "color": "MAYA_BLUE",
                    "status": "ALREADY_SCANNED",
                    "meal_type": prev_meal,
                    "message": format!("ALREADY SCANNED — {} · {}m {}s ago", prev_meal.to_uppercase(), mins, secs),
                    "elapsed_seconds": elapsed
                }),
            );
        }

        return json_response(
            409,
            serde_json::json!({"color":"RED","status":"RETRY","message":"Scan conflict. Please retry."}),
        );
    }

    // Notify this exact student's phone via silent FCM so their QR flips to GREEN/ORANGE immediately
    let fcm_event = format!("user_scanned:{meal_type}:{now_ts}");
    send_fcm_topic_message(&format!("user_{uid_for_fcm}"), &fcm_event, None, None).await;

    let color = if meal_type == "veg" {
        "GREEN"
    } else {
        "ORANGE"
    };
    json_response(
        200,
        serde_json::json!({
            "color": color,
            "status": "VERIFIED",
            "meal_type": meal_type,
            "message": format!("{} — Verified · 0m 0s ago", meal_type.to_uppercase()),
            "scanned_at": now_str
        }),
    )
}

async fn handle_counter_close(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    if !check_admin_header(&req, &state.admin_secret) {
        return json_response(403, serde_json::json!({ "error": "Unauthorized" }));
    }

    let payload: CounterCloseRequest = match parse_json_body(req.body()) {
        Ok(p) => p,
        Err(resp) => return Ok(resp),
    };

    // A distribution serves one hostel. Isolated test deployments use their own prefix.
    if state.object_prefix.is_empty() && payload.hostel_id != "SRM_IST_MAIN" {
        return json_response(400, serde_json::json!({"error":"Unknown hostel"}));
    }
    let now = Utc::now();
    let now_str = now.to_rfc3339();
    let closed_by = payload
        .closed_by
        .unwrap_or_else(|| "mess_admin".to_string());

    let Ok(day) =
        chrono::NaiveDate::parse_from_str(payload.counter_id.get(..10).unwrap_or(""), "%Y-%m-%d")
    else {
        return json_response(400, serde_json::json!({"error":"Invalid counter date"}));
    };
    // 1. Mark counter CLOSED in meal_counters
    use aws_sdk_dynamodb::types::{TransactWriteItem, Update};
    let history = Update::builder()
        .table_name(&state.counters_table)
        .key(
            "pk",
            AttributeValue::S(format!("HOSTEL#{}", payload.hostel_id)),
        )
        .key(
            "sk",
            AttributeValue::S(format!("COUNTER#{}", payload.counter_id)),
        )
        .condition_expression("attribute_exists(pk)")
        .update_expression("SET #s = :closed, closed_at = :at, closed_by = :by")
        .expression_attribute_names("#s", "status")
        .expression_attribute_values(":closed", AttributeValue::S("CLOSED".to_string()))
        .expression_attribute_values(":at", AttributeValue::S(now_str.clone()))
        .expression_attribute_values(":by", AttributeValue::S(closed_by))
        .build()?;
    if !change_session(
        state,
        &payload.hostel_id,
        &payload.counter_id,
        "",
        &now_str,
        TransactWriteItem::builder().update(history).build(),
    )
    .await?
    {
        let current = active_counter(state, &payload.hostel_id).await?;
        return json_response(
            409,
            serde_json::json!({"error":"Session has changed. Check the current counter.","counter":current}),
        );
    }

    // 2. Update meal_status.json -> closed
    write_meal_status(
        state,
        &payload.hostel_id,
        &payload.counter_id,
        "",
        "closed",
        &now_str,
    )
    .await?;

    // 3. Query all scans and build colored Excel (.xlsx) report
    let mut scans = state
        .ddb
        .query()
        .consistent_read(true)
        .table_name(&state.scans_table)
        .key_condition_expression("pk = :pk")
        .expression_attribute_values(":pk", AttributeValue::S(payload.counter_id.clone()))
        .into_paginator()
        .items()
        .send();

    let mut veg_count = 0u64;
    let mut nonveg_count = 0u64;
    let mut by_mess: BTreeMap<String, Vec<(String, String, String, String, String)>> =
        BTreeMap::new();
    let mut all_rows: Vec<(String, String, String, String, String)> = Vec::new();

    while let Some(next) = scans.next().await {
        let row = &next?;
        let user_id = attr_str(row, "user_id");
        let hostel_id = attr_str(row, "hostel_id");
        let meal_type = attr_str(row, "meal_type");
        let scanned_by = attr_str(row, "scanned_by");
        let scanned_at = attr_str(row, "scanned_at");

        if meal_type == "veg" {
            veg_count += 1;
        } else if meal_type == "nonveg" {
            nonveg_count += 1;
        }

        let tuple = (
            user_id,
            hostel_id.clone(),
            meal_type,
            scanned_by,
            scanned_at,
        );
        by_mess.entry(hostel_id).or_default().push(tuple.clone());
        all_rows.push(tuple);
    }

    let split_ts = |raw: &str| -> (String, String) {
        if let Ok(dt) = chrono::DateTime::parse_from_rfc3339(raw.trim()) {
            let ist = dt.with_timezone(&chrono::FixedOffset::east_opt(5 * 3600 + 30 * 60).unwrap());
            return (
                ist.format("%d %b %Y").to_string(),
                ist.format("%I:%M %p").to_string(),
            );
        }
        (raw.to_string(), String::new())
    };

    let mut first_dt: Option<chrono::DateTime<chrono::FixedOffset>> = None;
    let mut last_dt: Option<chrono::DateTime<chrono::FixedOffset>> = None;
    let ist_offset = chrono::FixedOffset::east_opt(5 * 3600 + 30 * 60).unwrap();
    for (_, _, _, _, sa) in &all_rows {
        if let Ok(dt) = chrono::DateTime::parse_from_rfc3339(sa.trim()) {
            let local = dt.with_timezone(&ist_offset);
            if first_dt.map_or(true, |f| local < f) {
                first_dt = Some(local);
            }
            if last_dt.map_or(true, |l| local > l) {
                last_dt = Some(local);
            }
        }
    }

    let _period_label = match (first_dt, last_dt) {
        (Some(s), Some(e)) => format!(
            "{}   •   {} – {} IST",
            s.format("%A, %d %b %Y"),
            s.format("%I:%M %p"),
            e.format("%I:%M %p")
        ),
        _ => format!("{}", day.format("%A, %d %b %Y")),
    };

    let total_served = veg_count + nonveg_count;
    let veg_pct = if total_served > 0 { (veg_count * 100) / total_served } else { 0 };
    let nonveg_pct = if total_served > 0 { (nonveg_count * 100) / total_served } else { 0 };
    let summary = format!(
        "  Total Served: {}   |   Veg: {} ({}%)   |   Non-Veg: {} ({}%)",
        total_served, veg_count, veg_pct, nonveg_count, nonveg_pct
    );

    let border_color = Color::RGB(0xCBD5E1);
    let title_fmt = Format::new()
        .set_bold()
        .set_font_size(15)
        .set_font_color(Color::White)
        .set_background_color(Color::RGB(0x1E293B))
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter);
    let subtitle_fmt = Format::new()
        .set_font_size(10)
        .set_font_color(Color::RGB(0xE2E8F0))
        .set_background_color(Color::RGB(0x334155))
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter);
    let summary_fmt = Format::new()
        .set_bold()
        .set_font_size(10)
        .set_font_color(Color::RGB(0x1E293B))
        .set_background_color(Color::RGB(0xE8EEF5))
        .set_border_bottom(rust_xlsxwriter::FormatBorder::Thin)
        .set_border_bottom_color(border_color)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter);
    let header_fmt = Format::new()
        .set_bold()
        .set_font_size(10)
        .set_font_color(Color::White)
        .set_background_color(Color::RGB(0x1E293B))
        .set_align(rust_xlsxwriter::FormatAlign::Center)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter)
        .set_border(rust_xlsxwriter::FormatBorder::Thin)
        .set_border_color(border_color);
    let veg_fmt = Format::new()
        .set_bold()
        .set_font_size(10)
        .set_background_color(Color::RGB(0xDCFCE7))
        .set_font_color(Color::RGB(0x166534))
        .set_align(rust_xlsxwriter::FormatAlign::Center)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter)
        .set_border(rust_xlsxwriter::FormatBorder::Thin)
        .set_border_color(border_color);
    let nonveg_fmt = Format::new()
        .set_bold()
        .set_font_size(10)
        .set_background_color(Color::RGB(0xFFEDD5))
        .set_font_color(Color::RGB(0x9A3412))
        .set_align(rust_xlsxwriter::FormatAlign::Center)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter)
        .set_border(rust_xlsxwriter::FormatBorder::Thin)
        .set_border_color(border_color);
    let cell_white_left = Format::new()
        .set_font_size(10)
        .set_font_color(Color::RGB(0x0F172A))
        .set_background_color(Color::White)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter)
        .set_border(rust_xlsxwriter::FormatBorder::Thin)
        .set_border_color(border_color);
    let cell_white_center = cell_white_left
        .clone()
        .set_align(rust_xlsxwriter::FormatAlign::Center);
    let cell_alt_left = cell_white_left
        .clone()
        .set_background_color(Color::RGB(0xF8FAFC));
    let cell_alt_center = cell_alt_left
        .clone()
        .set_align(rust_xlsxwriter::FormatAlign::Center);

    let title = "  HOSTEL 360".to_string();
    let brand_sub = "  Meal Verification Report".to_string();
    let date_label = match first_dt {
        Some(s) => format!("{}  ", s.format("%A, %d %b %Y")),
        None => format!("{}  ", day.format("%A, %d %b %Y")),
    };
    let time_meta = match (first_dt, last_dt) {
        (Some(s), Some(e)) => format!(
            "{} – {}  •  Verified: {}/{}  ",
            s.format("%I:%M %p"),
            e.format("%I:%M %p"),
            total_served,
            all_rows.len()
        ),
        _ => format!("Verified: {}/{}  ", total_served, all_rows.len()),
    };

    let right_date_fmt = Format::new()
        .set_bold()
        .set_font_size(10)
        .set_font_color(Color::White)
        .set_background_color(Color::RGB(0x1E293B))
        .set_align(rust_xlsxwriter::FormatAlign::Right)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter);
    let right_meta_fmt = Format::new()
        .set_font_size(10)
        .set_font_color(Color::RGB(0xE2E8F0))
        .set_background_color(Color::RGB(0x1E293B))
        .set_align(rust_xlsxwriter::FormatAlign::Right)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter);
    let stat_label_fmt = Format::new()
        .set_bold()
        .set_font_size(9)
        .set_font_color(Color::RGB(0x334155))
        .set_background_color(Color::RGB(0xE8EEF5))
        .set_align(rust_xlsxwriter::FormatAlign::Center)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter)
        .set_border(rust_xlsxwriter::FormatBorder::Thin)
        .set_border_color(border_color);
    let stat_val_fmt = |fg: u32, bg: u32| {
        Format::new()
            .set_bold()
            .set_font_size(12)
            .set_font_color(Color::RGB(fg))
            .set_background_color(Color::RGB(bg))
            .set_align(rust_xlsxwriter::FormatAlign::Center)
            .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter)
            .set_border(rust_xlsxwriter::FormatBorder::Thin)
            .set_border_color(border_color)
    };
    let unverified_fmt = Format::new()
        .set_bold()
        .set_font_size(10)
        .set_background_color(Color::RGB(0xF1F5F9))
        .set_font_color(Color::RGB(0x475569))
        .set_align(rust_xlsxwriter::FormatAlign::Center)
        .set_align(rust_xlsxwriter::FormatAlign::VerticalCenter)
        .set_border(rust_xlsxwriter::FormatBorder::Thin)
        .set_border_color(border_color);

    let _ = (&subtitle_fmt, &summary_fmt, &summary);
    let write_sheet = |ws: &mut rust_xlsxwriter::Worksheet,
                       rows: &[(String, String, String, String, String)]|
     -> Result<(), Error> {
        let row_veg = rows.iter().filter(|r| r.2 == "veg").count() as u64;
        let row_nonveg = rows.iter().filter(|r| r.2 == "nonveg").count() as u64;
        let row_verified = row_veg + row_nonveg;
        let row_unverified = (rows.len() as u64).saturating_sub(row_verified);

        ws.merge_range(0, 0, 0, 2, &title, &title_fmt)?;
        ws.merge_range(0, 3, 0, 4, &date_label, &right_date_fmt)?;
        ws.merge_range(1, 0, 1, 2, &brand_sub, &right_meta_fmt)?;
        ws.merge_range(1, 3, 1, 4, &time_meta, &right_meta_fmt)?;

        let stats = [
            ("TOTAL", rows.len() as u64, 0x1E293B, 0xF8FAFC),
            ("VERIFIED", row_verified, 0x0369A1, 0xE0F2FE),
            ("NOT VERIFIED", row_unverified, 0x475569, 0xF1F5F9),
            ("VEG", row_veg, 0x166534, 0xDCFCE7),
            ("NON-VEG", row_nonveg, 0x9A3412, 0xFFEDD5),
        ];
        for (col, (lbl, val, fg, bg)) in stats.iter().enumerate() {
            ws.write_string_with_format(2, col as u16, *lbl, &stat_label_fmt)?;
            ws.write_string_with_format(3, col as u16, &val.to_string(), &stat_val_fmt(*fg, *bg))?;
        }

        ws.set_row_height(0, 28.0)?;
        ws.set_row_height(1, 20.0)?;
        ws.set_row_height(2, 18.0)?;
        ws.set_row_height(3, 24.0)?;
        ws.set_row_height(4, 8.0)?;
        ws.set_row_height(5, 24.0)?;

        for (col, h) in ["Username", "Net ID", "Hostel", "Status", "Time"]
            .iter()
            .enumerate()
        {
            ws.write_string_with_format(5, col as u16, *h, &header_fmt)?;
        }

        let mut max_w = [18usize, 16, 16, 16, 14];
        for (idx, (uid, hid, mt, _sb, sa)) in rows.iter().enumerate() {
            let r = (idx + 6) as u32;
            ws.set_row_height(r, 20.0)?;
            let is_alt = idx % 2 == 1;
            let left_fmt = if is_alt { &cell_alt_left } else { &cell_white_left };
            let center_fmt = if is_alt { &cell_alt_center } else { &cell_white_center };
            let (meal_label, badge_fmt, time_str) = if mt == "veg" {
                ("VEG", &veg_fmt, split_ts(sa).1)
            } else if mt == "nonveg" {
                ("NON-VEG", &nonveg_fmt, split_ts(sa).1)
            } else {
                ("NOT VERIFIED", &unverified_fmt, "—".to_string())
            };

            ws.write_string_with_format(r, 0, uid, left_fmt)?;
            ws.write_string_with_format(r, 1, uid, left_fmt)?;
            ws.write_string_with_format(r, 2, hid, center_fmt)?;
            ws.write_string_with_format(r, 3, meal_label, badge_fmt)?;
            ws.write_string_with_format(r, 4, &time_str, center_fmt)?;

            let lens = [
                uid.len() + 4,
                uid.len() + 4,
                hid.len() + 4,
                meal_label.len() + 4,
                time_str.len() + 4,
            ];
            for c in 0..5 {
                if lens[c] > max_w[c] {
                    max_w[c] = lens[c];
                }
            }
        }

        for (c, w) in max_w.iter().enumerate() {
            ws.set_column_width(c as u16, (*w).clamp(14, 34) as f64)?;
        }
        ws.set_freeze_panes(6, 0)?;
        if !rows.is_empty() {
            ws.autofilter(5, 0, (5 + rows.len()) as u32, 4)?;
        }
        Ok(())
    };

    let mut workbook = Workbook::new();
    let main_sheet = workbook.add_worksheet();
    main_sheet.set_name("All Students")?;
    write_sheet(main_sheet, &all_rows)?;

    for (mess_name, rows) in &by_mess {
        let safe_name: String = mess_name.chars().take(28).collect();
        let ws = workbook.add_worksheet();
        ws.set_name(&safe_name)?;
        write_sheet(ws, rows)?;
    }

    let xlsx_bytes = workbook.save_to_buffer()?;
    let report_key = format!(
        "{}{}/{}/{}.xlsx",
        state.object_prefix,
        day.format("%Y"),
        day.format("%m"),
        payload.counter_id
    );
    state
        .s3
        .put_object()
        .bucket(&state.reports_bucket)
        .key(&report_key)
        .content_type("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        .body(ByteStream::from(xlsx_bytes))
        .send()
        .await?;

    json_response(
        200,
        serde_json::json!({
            "ok": true,
            "counter_id": payload.counter_id,
            "status": "CLOSED",
            "total_scanned": veg_count + nonveg_count,
            "veg": veg_count,
            "nonveg": nonveg_count,
            "report_s3_key": report_key,
            "closed_at": now_str
        }),
    )
}

async fn handle_report_download(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    if !check_admin_header(&req, &state.admin_secret) {
        return json_response(403, serde_json::json!({ "error": "Unauthorized" }));
    }

    let params = req.query_string_parameters();
    let Some(key) = params.first("key") else {
        return json_response(
            400,
            serde_json::json!({ "error": "Missing query param: key" }),
        );
    };

    let presign_cfg = PresigningConfig::expires_in(Duration::from_secs(900))?;
    let presigned = state
        .s3
        .get_object()
        .bucket(&state.reports_bucket)
        .key(key)
        .presigned(presign_cfg)
        .await?;

    json_response(
        200,
        serde_json::json!({
            "ok": true,
            "key": key,
            "expires_in_seconds": 900,
            "download_url": presigned.uri()
        }),
    )
}

#[derive(Deserialize)]
struct LoginRequest {
    net_id: String,
    password: String,
}

async fn handle_login(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    let payload: LoginRequest = match parse_json_body(req.body()) {
        Ok(p) => p,
        Err(resp) => return Ok(resp),
    };

    let net_id = payload.net_id.trim().to_string();
    if net_id.is_empty() || payload.password.is_empty() {
        return json_response(
            400,
            serde_json::json!({ "ok": false, "error": "NetID and password are required" }),
        );
    }

    let res = state
        .ddb
        .get_item()
        .table_name(&state.table_name)
        .key("pk", AttributeValue::S(format!("USER#{net_id}")))
        .key("sk", AttributeValue::S("PROFILE".to_string()))
        .send()
        .await?;

    let Some(item) = res.item() else {
        // Fallback: check test_users table (partition key: netid) for students
        let test_res = state
            .ddb
            .get_item()
            .table_name("test_users")
            .key("netid", AttributeValue::S(net_id.clone()))
            .send()
            .await;

        if let Ok(t) = test_res {
            if let Some(t_item) = t.item() {
                if attr_str(t_item, "password") == payload.password {
                    return json_response(
                        200,
                        serde_json::json!({
                            "ok": true,
                            "net_id": net_id,
                            "role": "student",
                            "hostel_id": "SRM_IST_MAIN",
                            "profile": {
                                "net_id": net_id,
                                "name": attr_str(t_item, "name"),
                                "email": attr_str(t_item, "email"),
                                "hostel": attr_str(t_item, "hostel"),
                                "room_number": attr_str(t_item, "room_number"),
                                "laundry": attr_str(t_item, "laundry")
                            }
                        }),
                    );
                }
            }
        }

        return json_response(
            401,
            serde_json::json!({ "ok": false, "error": "Invalid NetID or password" }),
        );
    };

    let stored_password = attr_str(item, "password");
    if stored_password != payload.password {
        return json_response(
            401,
            serde_json::json!({ "ok": false, "error": "Invalid NetID or password" }),
        );
    }

    let role = attr_str(item, "role");
    let hostel_id = attr_str(item, "hostel_id");
    let hostel_id = if hostel_id.is_empty() {
        "SRM_IST_MAIN".to_string()
    } else {
        hostel_id
    };

    json_response(
        200,
        serde_json::json!({
            "ok": true,
            "net_id": net_id,
            "role": if role.is_empty() { "student".to_string() } else { role },
            "hostel_id": hostel_id
        }),
    )
}

// Resolve both halves of the first token frame in one round trip. Re-read
// ACTIVE so a close or replacement during the scan lookup wins.
async fn handle_token_state(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    let params = req.query_string_parameters();
    let hostel = params.first("hostel_id").unwrap_or("");
    let user = params.first("user_id").unwrap_or("");
    if hostel.is_empty() || user.is_empty() {
        return json_response(
            400,
            serde_json::json!({"error":"Missing hostel or student"}),
        );
    }
    let mut current = active_counter(state, hostel).await?;
    for _ in 0..3 {
        if current["status"] == "closed" {
            return json_response(
                200,
                serde_json::json!({"ok":true,"counter":current,"scanned":false,"counter_open":false}),
            );
        }
        let Some(id) = current["counter_id"]
            .as_str()
            .filter(|id| !id.is_empty() && current["status"] == "open")
        else {
            break;
        };
        let record = state
            .ddb
            .get_item()
            .table_name(&state.scans_table)
            .key("pk", AttributeValue::S(id.to_owned()))
            .key("sk", AttributeValue::S(user.to_owned()))
            .consistent_read(true)
            .send()
            .await?;
        let latest = active_counter(state, hostel).await?;
        if latest != current {
            current = latest;
            continue;
        }
        let mut result =
            serde_json::json!({"ok":true,"counter":current,"counter_open":true,"scanned":false});
        if let Some(row) = record.item() {
            if attr_str(row, "hostel_id") != hostel {
                break;
            }
            let Some(epoch) = row
                .get("scanned_epoch")
                .and_then(|v| v.as_n().ok())
                .and_then(|v| v.parse::<i64>().ok())
            else {
                break;
            };
            result["scanned"] = true.into();
            result["scanned_epoch"] = epoch.into();
            result["meal_type"] = attr_str(row, "meal_type").into();
        } else {
            let active = state
                .ddb
                .get_item()
                .table_name(&state.scans_table)
                .key("pk", AttributeValue::S(format!("ACTIVE_QR#{id}")))
                .key("sk", AttributeValue::S(user.to_owned()))
                .consistent_read(true)
                .send()
                .await?;
            result["qr_generated"] = active.item().is_some().into();
        }
        let mut response = json_response(200, result)?;
        response
            .headers_mut()
            .insert("cache-control", "private, no-store".parse()?);
        return Ok(response);
    }
    json_response(
        503,
        serde_json::json!({"error":"Session unavailable. Retry shortly."}),
    )
}

async fn handle_student_scan_status(
    state: &AppState,
    req: Request,
) -> Result<Response<Body>, Error> {
    let params = req.query_string_parameters();
    let counter_id = params.first("counter_id").unwrap_or("");
    let user_id = params.first("user_id").unwrap_or("");
    if counter_id.is_empty() || user_id.is_empty() {
        return json_response(
            400,
            serde_json::json!({ "ok": false, "error": "Missing counter_id or user_id" }),
        );
    }

    let hostel = params.first("hostel_id").unwrap_or("SRM_IST_MAIN");
    let current = active_counter(state, hostel).await?;
    if !current.is_null() && (current["status"] != "open" || current["counter_id"] != counter_id) {
        return json_response(
            200,
            serde_json::json!({"ok":true,"scanned":false,"counter_open":false,"counter":current}),
        );
    }
    let existing = state
        .ddb
        .get_item()
        .table_name(&state.scans_table)
        .key("pk", AttributeValue::S(counter_id.to_string()))
        .key("sk", AttributeValue::S(user_id.to_string()))
        .consistent_read(true)
        .send()
        .await?;

    if let Some(prev) = existing.item() {
        let meal_type = attr_str(prev, "meal_type");
        let scanned_epoch: i64 = prev
            .get("scanned_epoch")
            .and_then(|v| v.as_n().ok())
            .and_then(|s| s.parse().ok())
            .unwrap_or(0);
        return json_response(
            200,
            serde_json::json!({
                "ok": true,
                "counter_open": !current.is_null(), "scanned": true,
                "meal_type": meal_type,
                "scanned_epoch": scanned_epoch
            }),
        );
    }

    let active = state
        .ddb
        .get_item()
        .table_name(&state.scans_table)
        .key("pk", AttributeValue::S(format!("ACTIVE_QR#{counter_id}")))
        .key("sk", AttributeValue::S(user_id.to_string()))
        .consistent_read(true)
        .send()
        .await?;

    json_response(
        200,
        serde_json::json!({
            "ok": true,
            "scanned": false,
            "counter_open": !current.is_null(),
            "qr_generated": active.item().is_some()
        }),
    )
}

#[derive(Deserialize)]
struct TokenActivateRequest {
    user_id: String,
    hostel_id: String,
    counter_id: String,
}

async fn handle_token_activate(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    let payload: TokenActivateRequest = match parse_json_body(req.body()) {
        Ok(p) => p,
        Err(resp) => return Ok(resp),
    };
    let user_id = payload.user_id.trim();
    let hostel_id = payload.hostel_id.trim();
    let counter_id = payload.counter_id.trim();
    if user_id.is_empty() || hostel_id.is_empty() || counter_id.is_empty() {
        return json_response(
            400,
            serde_json::json!({ "ok": false, "error": "Missing user_id, hostel_id, or counter_id" }),
        );
    }

    use aws_sdk_dynamodb::types::{ConditionCheck, Put, TransactWriteItem};
    let now = Utc::now();
    let open = ConditionCheck::builder()
        .table_name(&state.counters_table)
        .key("pk", AttributeValue::S(format!("HOSTEL#{hostel_id}")))
        .key("sk", AttributeValue::S("ACTIVE".into()))
        .condition_expression("#s = :open AND counter_id = :id")
        .expression_attribute_names("#s", "status")
        .expression_attribute_values(":open", AttributeValue::S("OPEN".into()))
        .expression_attribute_values(":id", AttributeValue::S(counter_id.to_string()))
        .build()?;
    let marker = Put::builder()
        .table_name(&state.scans_table)
        .item("pk", AttributeValue::S(format!("ACTIVE_QR#{counter_id}")))
        .item("sk", AttributeValue::S(user_id.to_string()))
        .item("user_id", AttributeValue::S(user_id.to_string()))
        .item("hostel_id", AttributeValue::S(hostel_id.to_string()))
        .item("counter_id", AttributeValue::S(counter_id.to_string()))
        .item("activated_at", AttributeValue::S(now.to_rfc3339()))
        .item("activated_epoch", AttributeValue::N(now.timestamp().to_string()))
        .build()?;

    if let Err(error) = state
        .ddb
        .transact_write_items()
        .transact_items(TransactWriteItem::builder().condition_check(open).build())
        .transact_items(TransactWriteItem::builder().put(marker).build())
        .send()
        .await
    {
        if let Some(aws_sdk_dynamodb::operation::transact_write_items::TransactWriteItemsError::TransactionCanceledException(_)) =
            error.as_service_error()
        {
            return json_response(
                403,
                serde_json::json!({ "ok": false, "counter_open": false, "error": "Counter is closed" }),
            );
        }
        return Err(error.into());
    }

    let secret = env::var("QR_HMAC_SECRET").unwrap_or_default();
    if secret.is_empty() {
        return json_response(
            500,
            serde_json::json!({ "ok": false, "error": "Server signing key is not configured" }),
        );
    }

    let now_ts = now.timestamp();
    let current_slot = now_ts / 30;
    let mut slots = Vec::with_capacity(3);
    for slot in [current_slot, current_slot + 1, current_slot + 2] {
        let sig = sign_qr_slot(user_id, hostel_id, counter_id, slot, &secret)?;
        slots.push(serde_json::json!({ "slot": slot, "sig": sig }));
    }

    let mut response = json_response(
        200,
        serde_json::json!({
            "ok": true,
            "qr_generated": true,
            "counter_id": counter_id,
            "server_epoch": now_ts,
            "slots": slots,
        }),
    )?;
    response
        .headers_mut()
        .insert("cache-control", "private, no-store".parse()?);
    Ok(response)
}

async fn handle_reports_list(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    if !check_admin_header(&req, &state.admin_secret) {
        return json_response(403, serde_json::json!({ "error": "Unauthorized" }));
    }
    let params = req.query_string_parameters();
    let prefix = format!(
        "{}{}",
        state.object_prefix,
        params.first("prefix").unwrap_or("")
    );

    let mut list_req = state.s3.list_objects_v2().bucket(&state.reports_bucket);
    if !prefix.is_empty() {
        list_req = list_req.prefix(prefix);
    }
    let mut pages = list_req.into_paginator().send();
    let mut files = Vec::new();
    while let Some(page) = pages.next().await {
        for obj in page?.contents() {
            files.push(serde_json::json!({
                "key": obj.key().unwrap_or_default(),
                "size": obj.size().unwrap_or(0),
                "last_modified": obj.last_modified().map(|d| d.to_string()).unwrap_or_default()
            }));
        }
    }

    json_response(200, serde_json::json!({ "ok": true, "files": files }))
}

async fn handle_student_profile(state: &AppState, req: Request) -> Result<Response<Body>, Error> {
    let params = req.query_string_parameters();
    let net_id = params.first("net_id").unwrap_or("").trim().to_string();
    if net_id.is_empty() {
        return json_response(400, serde_json::json!({ "ok": false, "error": "Missing net_id" }));
    }

    let test_res = state
        .ddb
        .get_item()
        .table_name("test_users")
        .key("netid", AttributeValue::S(net_id.clone()))
        .send()
        .await?;

    if let Some(t_item) = test_res.item() {
        return json_response(
            200,
            serde_json::json!({
                "ok": true,
                "net_id": net_id,
                "name": attr_str(t_item, "name"),
                "email": attr_str(t_item, "email"),
                "hostel": attr_str(t_item, "hostel"),
                "room_number": attr_str(t_item, "room_number"),
                "laundry": attr_str(t_item, "laundry")
            }),
        );
    }

    json_response(404, serde_json::json!({ "ok": false, "error": "Student not found" }))
}

fn parse_json_body<T: serde::de::DeserializeOwned>(body: &Body) -> Result<T, Response<Body>> {
    match body {
        Body::Text(t) => serde_json::from_str(t).map_err(|e| {
            Response::builder()
                .status(400)
                .header("content-type", "application/json")
                .body(Body::from(
                    serde_json::json!({ "ok": false, "error": format!("Invalid JSON: {e}") })
                        .to_string(),
                ))
                .expect("valid 400 response")
        }),
        Body::Binary(b) => serde_json::from_slice(b).map_err(|e| {
            Response::builder()
                .status(400)
                .header("content-type", "application/json")
                .body(Body::from(
                    serde_json::json!({ "ok": false, "error": format!("Invalid JSON: {e}") })
                        .to_string(),
                ))
                .expect("valid 400 response")
        }),
        Body::Empty => Err(Response::builder()
            .status(400)
            .header("content-type", "application/json")
            .body(Body::from(
                serde_json::json!({ "ok": false, "error": "Empty body" }).to_string(),
            ))
            .expect("valid 400 response")),
    }
}

async fn router(state: AppState, req: Request) -> Result<Response<Body>, Error> {
    let method = req.method().as_str();
    let path = req.uri().path();

    match (method, path) {
        ("GET", "/health") => json_response(
            200,
            serde_json::json!({ "status": "ok", "build": "mess-1.1.3-sync3" }),
        ),
        ("GET", "/student/profile") => handle_student_profile(&state, req).await,
        ("GET", "/student/token-state") => handle_token_state(&state, req).await,
        ("POST", "/student/token-activate") => handle_token_activate(&state, req).await,
        ("GET", "/student/scan-status") => handle_student_scan_status(&state, req).await,
        ("GET", "/admin/reports/list") => handle_reports_list(&state, req).await,
        ("POST", "/auth/login") => handle_login(&state, req).await,
        ("POST", "/admin/menu") => handle_menu_update(&state, req).await,
        ("POST", "/admin/notice") => handle_notice_create(&state, req).await,
        ("DELETE", "/admin/notice") => handle_notice_delete(&state, req).await,
        ("POST", "/admin/counter/start") => handle_counter_start(&state, req).await,
        ("POST", "/admin/counter/scan") => handle_counter_scan(&state, req).await,
        ("POST", "/admin/counter/close") => handle_counter_close(&state, req).await,
        ("GET", "/admin/counter/report") => handle_report_download(&state, req).await,
        _ => json_response(404, serde_json::json!({ "error": "Not found" })),
    }
}

#[tokio::main]
async fn main() -> Result<(), Error> {
    let config = aws_config::load_from_env().await;
    let state = AppState {
        ddb: aws_sdk_dynamodb::Client::new(&config),
        s3: aws_sdk_s3::Client::new(&config),
        cf: aws_sdk_cloudfront::Client::new(&config),
        table_name: env::var("TABLE_NAME").unwrap_or_else(|_| "mess_menu".to_string()),
        counters_table: env::var("COUNTERS_TABLE").unwrap_or_else(|_| "meal_counters".to_string()),
        scans_table: env::var("SCANS_TABLE").unwrap_or_else(|_| "meal_scans".to_string()),
        bucket_name: env::var("BUCKET_NAME")
            .unwrap_or_else(|_| "hostel-static-984021555028".to_string()),
        object_prefix: env::var("OBJECT_PREFIX").unwrap_or_default(),
        reports_bucket: env::var("REPORTS_BUCKET")
            .unwrap_or_else(|_| "hostel-reports-permanent-984021555028".to_string()),
        distribution_id: env::var("CLOUDFRONT_DISTRIBUTION_ID").ok(),
        admin_secret: env::var("ADMIN_SECRET").ok(),
    };

    run(service_fn(move |req| {
        let state = state.clone();
        async move { router(state, req).await }
    }))
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_json_body_returns_400_on_empty_and_invalid_json() {
        let empty = parse_json_body::<serde_json::Value>(&Body::Empty);
        assert_eq!(empty.unwrap_err().status().as_u16(), 400);

        let bad = parse_json_body::<serde_json::Value>(&Body::Text("{not-json".into()));
        assert_eq!(bad.unwrap_err().status().as_u16(), 400);

        let missing = parse_json_body::<LoginRequest>(&Body::Text("{}".into()));
        assert_eq!(missing.err().expect("expected 400 error").status().as_u16(), 400);
    }

    #[test]
    fn parse_json_body_accepts_valid_text_and_binary() {
        let text = parse_json_body::<LoginRequest>(&Body::Text(
            r#"{"net_id":"u1","password":"p1"}"#.into(),
        ))
        .expect("valid text json");
        assert_eq!(text.net_id, "u1");
        assert_eq!(text.password, "p1");

        let bin = parse_json_body::<LoginRequest>(&Body::Binary(
            br#"{"net_id":"u2","password":"p2"}"#.to_vec(),
        ))
        .expect("valid binary json");
        assert_eq!(bin.net_id, "u2");
        assert_eq!(bin.password, "p2");
    }

    #[test]
    fn qr_hmac_signature_is_16_hex_chars_and_deterministic() {
        let sig1 = sign_qr_slot("u1", "SRM_IST_MAIN", "c1", 59933100, "test-secret")
            .expect("sign should succeed");
        let sig2 = sign_qr_slot("u1", "SRM_IST_MAIN", "c1", 59933100, "test-secret")
            .expect("sign should succeed");
        assert_eq!(sig1, sig2);
        assert_eq!(sig1.len(), 16);
        assert!(sig1.chars().all(|c| c.is_ascii_hexdigit()));
    }
}
