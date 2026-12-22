use super::*;
use hmac::{Hmac, Mac};
use jsonwebtoken::{decode, encode, Algorithm, DecodingKey, EncodingKey, Header, Validation};
use sha2::Sha256;

#[derive(Serialize, Deserialize, Clone)]
pub struct Session {
    pub sub: String,
    pub hostel: String,
    pub role: String,
    pub exp: i64,
}
fn secret(name: &str) -> Result<String, Error> {
    let key = env::var(name)?;
    if key.len() < 32 {
        return Err("Missing or short server key".into());
    }
    Ok(key)
}
pub fn mint(id: &str, hostel: &str, role: &str) -> Result<String, Error> {
    let user = Session {
        sub: id.into(),
        hostel: hostel.into(),
        role: role.into(),
        exp: Utc::now().timestamp() + 3600,
    };
    Ok(encode(
        &Header::default(),
        &user,
        &EncodingKey::from_secret(secret("SESSION_SECRET")?.as_bytes()),
    )?)
}
pub fn identity(req: &Request) -> Option<Session> {
    let bearer = req
        .headers()
        .get("authorization")?
        .to_str()
        .ok()?
        .strip_prefix("Bearer ")?;
    let mut rules = Validation::new(Algorithm::HS256);
    rules.leeway = 0;
    decode::<Session>(
        bearer,
        &DecodingKey::from_secret(secret("SESSION_SECRET").ok()?.as_bytes()),
        &rules,
    )
    .ok()
    .map(|x| x.claims)
}
pub fn denied() -> Result<Response<Body>, Error> {
    json_response(403, serde_json::json!({"ok":false,"error":"Access denied"}))
}
pub fn input(req: &Request) -> serde_json::Value {
    serde_json::from_slice(req.body().as_ref()).unwrap_or_default()
}
pub fn allowed(s: &Session, path: &str, uid: &str, hostel: &str) -> bool {
    if s.sub.is_empty() || s.hostel.is_empty() || s.hostel != hostel {
        return false;
    }
    match path {
        "/student/scan-status"
        | "/student/token-state"
        | "/student/profile"
        | "/student/device"
        | "/student/issue" => s.role == "student" && s.sub == uid,
        "/admin/counter/scan" => {
            matches!(s.role.as_str(), "counter" | "mess_admin" | "super_admin")
        }
        _ => false,
    }
}
fn mac(key: &[u8], uid: &str, h: &str, c: &str, slot: i64) -> Hmac<Sha256> {
    let mut m = Hmac::<Sha256>::new_from_slice(key).expect("HMAC accepts variable length keys");
    m.update(&serde_json::to_vec(&("h360-v2", uid, h, c, slot)).unwrap());
    m
}
fn valid_at(now: i64, slot: i64) -> bool {
    slot <= now && now.saturating_sub(slot) < 30
}
pub fn valid(p: &CounterScanRequest, slot: i64, sig: &str) -> Result<bool, Error> {
    if !valid_at(Utc::now().timestamp(), slot) || sig.len() != 64 {
        return Ok(false);
    }
    Ok(mac(
        secret("QR_HMAC_SECRET")?.as_bytes(),
        &p.user_id,
        &p.hostel_id,
        &p.counter_id,
        slot,
    )
    .verify_slice(&hex::decode(sig).unwrap_or_default())
    .is_ok())
}
pub async fn issue(
    state: &AppState,
    s: &Session,
    body: &serde_json::Value,
) -> Result<Response<Body>, Error> {
    let id = body["counter_id"].as_str().unwrap_or_default();
    if id.is_empty() {
        return denied();
    }
    let counter = active_counter(state, &s.hostel).await?;
    if counter["status"] != "open" || counter["counter_id"] != id {
        return denied();
    }
    let meal = state
        .ddb
        .get_item()
        .table_name(&state.scans_table)
        .key("pk", AttributeValue::S(id.into()))
        .key("sk", AttributeValue::S(s.sub.clone()))
        .consistent_read(true)
        .send()
        .await?;
    if meal.item().is_some() {
        return json_response(409, serde_json::json!({"scanned":true}));
    }
    let slot = Utc::now().timestamp();
    let sig = hex::encode(
        mac(
            secret("QR_HMAC_SECRET")?.as_bytes(),
            &s.sub,
            &s.hostel,
            id,
            slot,
        )
        .finalize()
        .into_bytes(),
    );
    json_response(200, serde_json::json!({"slot":slot,"sig":sig}))
}
pub async fn device(
    state: &AppState,
    s: &Session,
    body: &serde_json::Value,
) -> Result<Response<Body>, Error> {
    let token = body["token"].as_str().unwrap_or_default();
    if !(20..=4096).contains(&token.len()) {
        return denied();
    }
    state
        .ddb
        .put_item()
        .table_name(env::var("DEVICES_TABLE")?)
        .item(
            "pk",
            AttributeValue::S(serde_json::to_string(&(&s.hostel, &s.sub))?),
        )
        .item("token", AttributeValue::S(token.into()))
        .item("expires", AttributeValue::N(s.exp.to_string()))
        .send()
        .await?;
    json_response(200, serde_json::json!({"ok":true}))
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn window() {
        assert!(valid_at(62, 33));
        assert!(!valid_at(63, 33));
        assert!(!valid_at(60, 61));
        assert!(valid_at(89, 89));
    }
    #[test]
    fn binding() {
        let tag = mac(b"test", "a", "b", "c", 1).finalize().into_bytes();
        for (u, h, c, n) in [
            ("z", "b", "c", 1),
            ("a", "x", "c", 1),
            ("a", "b", "d", 1),
            ("a", "b", "c", 2),
        ] {
            assert!(mac(b"test", u, h, c, n).verify_slice(&tag).is_err());
        }
        assert!(mac(b"test", "a", "b", "c", 1).verify_slice(&tag).is_ok());
    }
    #[test]
    fn isolation() {
        let mut s = Session {
            sub: "a".into(),
            hostel: "h".into(),
            role: "student".into(),
            exp: 1,
        };
        assert!(allowed(&s, "/student/issue", "a", "h"));
        assert!(!allowed(&s, "/student/scan-status", "b", "h"));
        assert!(!allowed(&s, "/admin/counter/scan", "a", "h"));
        s.role = "counter".into();
        assert!(!allowed(&s, "/admin/counter/scan", "a", "other"));
        assert!(allowed(&s, "/admin/counter/scan", "a", "h"));
        assert!(!allowed(&s, "/student/issue", "a", "h"));
    }
    #[test]
    fn no_admin_default() {
        let r = Request::default();
        assert!(!check_admin_header(&r, &None));
        assert!(!check_admin_header(&r, &Some(String::new())));
    }
}
