"""DynamoDB Streams consumer. Delivery is at least once, never proof of a meal."""
import json
import os
import time
from functools import lru_cache


@lru_cache(maxsize=1)
def services():
    import boto3
    import firebase_admin
    from firebase_admin import credentials, messaging
    secret = boto3.client("secretsmanager").get_secret_value(
        SecretId=os.environ["FIREBASE_SECRET_ARN"])["SecretString"]
    firebase_admin.initialize_app(credentials.Certificate(json.loads(secret)))
    return boto3.resource("dynamodb").Table(os.environ["DEVICES_TABLE"]), messaging


def deliver(record, now):
    if record["eventName"] != "INSERT":
        return
    image = record["dynamodb"]["NewImage"]
    timestamp = int(image["scanned_epoch"]["N"])
    if now - timestamp >= 60:
        return
    key = {"pk": json.dumps([image["hostel_id"]["S"], image["user_id"]["S"]],
                             ensure_ascii=False, separators=(",", ":"))}
    table, messaging = services()
    device = table.get_item(Key=key, ConsistentRead=True).get("Item")
    if not device or int(device["expires"]) <= now:
        return
    token = device["token"]
    try:
        messaging.send(messaging.Message(
            token=token,
            data={"event": "user_scanned:refresh", "event_id": record["eventID"]},
            android=messaging.AndroidConfig(priority="high", ttl=30)))
    except messaging.UnregisteredError:
        try:
            table.delete_item(Key=key, ConditionExpression="#t = :t",
                              ExpressionAttributeNames={"#t": "token"},
                              ExpressionAttributeValues={":t": token})
        except table.meta.client.exceptions.ConditionalCheckFailedException:
            pass  # A newly registered device superseded this one.


def handler(event, context):
    for record in event["Records"]:
        try:
            deliver(record, int(time.time()))
        except Exception as exc:
            print("Notification failure", type(exc).__name__)
            return {"batchItemFailures": [
                {"itemIdentifier": record["dynamodb"]["SequenceNumber"]}]}
    return {"batchItemFailures": []}
