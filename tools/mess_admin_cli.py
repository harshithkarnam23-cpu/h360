#!/usr/bin/env python3
"""Terminal Mess Admin Portal (Menu Service & Counter Service)."""

import json
import os
import sys
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

API_BASE = os.environ.get(
    "HOSTEL_API_URL",
    "https://jqe6yypbrvrp4lpoqu3x2bwnqy0nyyaa.lambda-url.ap-south-1.on.aws",
).rstrip("/")
CDN_BASE = os.environ.get(
    "HOSTEL_CDN_URL",
    "https://d3opuiwahec5k1.cloudfront.net",
).rstrip("/")
ADMIN_SECRET = os.environ.get("ADMIN_SECRET", "")
DEFAULT_HOSTEL = os.environ.get("HOSTEL_ID", "SRM_IST_MAIN")
MENU_SEED_FILE = Path(__file__).with_name("srm_mess_menu.json")

DAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
MEALS = ["breakfast", "lunch", "snacks", "dinner"]


def request_json(url, method="GET", payload=None, admin=False):
    headers = {"Accept": "application/json"}
    data = None
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if admin and ADMIN_SECRET:
        headers["x-admin-secret"] = ADMIN_SECRET
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            return e.code, json.loads(raw)
        except json.JSONDecodeError:
            return e.code, {"error": raw}
    except Exception as e:
        return 0, {"error": str(e)}


def fetch_current_items(day, meal):
    """Fetch live menu items for a given day/meal (checking today's override if applicable)."""
    code, body = request_json(f"{CDN_BASE}/menu.json")
    if code != 200:
        print(f"[Error] Could not fetch menu (HTTP {code}): {body}")
        return [], False
    today_str = datetime.now().strftime("%Y-%m-%d")
    today_wd = datetime.now().strftime("%A").lower()
    overrides = body.get("overrides", {})
    if day == today_wd and meal in overrides.get(today_str, {}):
        return list(overrides[today_str][meal].get("items", [])), True
    weekly = body.get("weekly", {})
    return list(weekly.get(day, {}).get(meal, {}).get("items", [])), False


def menu_change_flow():
    print("\n--- Menu Change ---")
    for i, d in enumerate(DAYS, 1):
        print(f"  {i}. {d.capitalize()}")
    day_input = input("Select day (1-7 or name): ").strip().lower()
    if day_input.isdigit() and 1 <= int(day_input) <= 7:
        day = DAYS[int(day_input) - 1]
    elif day_input in DAYS:
        day = day_input
    else:
        print("Invalid day.")
        return

    print("\nMeals:")
    for i, m in enumerate(MEALS, 1):
        print(f"  {i}. {m.capitalize()}")
    meal_input = input("Select meal (1-4 or name): ").strip().lower()
    if meal_input.isdigit() and 1 <= int(meal_input) <= 4:
        meal = MEALS[int(meal_input) - 1]
    elif meal_input in MEALS:
        meal = meal_input
    else:
        print("Invalid meal.")
        return

    items, is_override = fetch_current_items(day, meal)
    tag = " [TEMP OVERRIDE FOR TODAY]" if is_override else " [PERMANENT]"
    print(f"\nCurrent {day.capitalize()} - {meal.capitalize()}{tag}:")
    if not items:
        print("  (No items found)")
    else:
        for i, item in enumerate(items, 1):
            print(f"  {i}. {item}")

    print("\nEdit options:")
    print("  - Enter item number to replace it")
    print("  - Type 'a' to add a new item")
    print("  - Type 'd' to delete an item")
    print("  - Type 's' to save changes")
    print("  - Type 'c' to cancel")

    changed = False
    while True:
        cmd = input("\nAction (number / a / d / s / c): ").strip().lower()
        if cmd == "c":
            print("Cancelled.")
            return
        if cmd == "s":
            if not changed:
                print("No changes made.")
                return
            break
        if cmd == "a":
            new_item = input("New item name: ").strip()
            if new_item:
                items.append(new_item)
                changed = True
                print(f"Added: {new_item}")
        elif cmd == "d":
            num = input("Item number to delete: ").strip()
            if num.isdigit() and 1 <= int(num) <= len(items):
                removed = items.pop(int(num) - 1)
                changed = True
                print(f"Removed: {removed}")
            else:
                print("Invalid item number.")
        elif cmd.isdigit() and 1 <= int(cmd) <= len(items):
            idx = int(cmd) - 1
            old = items[idx]
            new_item = input(f"Replace '{old}' with: ").strip()
            if new_item:
                items[idx] = new_item
                changed = True
                print(f"Updated #{idx + 1}: {old} -> {new_item}")
        else:
            print("Invalid input.")

        print(f"\nUpdated {day.capitalize()} - {meal.capitalize()} (unsaved):")
        for i, item in enumerate(items, 1):
            print(f"  {i}. {item}")

    print("\nHow do you want to save this change?")
    print("  1. Permanent Change (updates the weekly menu permanently)")
    print("  2. Temporary Change (today only; reverts to permanent menu tomorrow)")
    save_choice = input("Choose [1/2]: ").strip()

    today_str = datetime.now().strftime("%Y-%m-%d")
    if save_choice == "2":
        payload = {
            "hostel_id": DEFAULT_HOSTEL,
            "mode": "override",
            "date": today_str,
            "meal": meal,
            "items": items,
            "updated_by": "mess_admin_cli",
        }
        label = f"Temporary override for {today_str}"
    elif save_choice == "1":
        payload = {
            "hostel_id": DEFAULT_HOSTEL,
            "mode": "permanent",
            "weekday": day,
            "meal": meal,
            "items": items,
            "updated_by": "mess_admin_cli",
        }
        label = f"Permanent menu ({day} - {meal})"
    else:
        print("Invalid choice. Not saved.")
        return

    code, body = request_json(f"{API_BASE}/admin/menu", method="POST", payload=payload, admin=True)
    if code == 200:
        print(f"\n[Saved] {label} updated successfully!")
    else:
        print(f"\n[Error] HTTP {code}: {body}")


def notice_flow():
    print("\n--- Notice Service ---")
    title = input("Notice Title: ").strip()
    message = input("Notice Message: ").strip()
    priority = input("Priority (normal/high/urgent) [normal]: ").strip().lower() or "normal"
    hostel_id = input(f"Hostel ID (or ALL) [{DEFAULT_HOSTEL}]: ").strip() or DEFAULT_HOSTEL
    if not title or not message:
        print("Title and message are required.")
        return
    payload = {
        "hostel_id": hostel_id,
        "title": title,
        "message": message,
        "priority": priority,
        "created_by": "mess_admin_cli",
    }
    code, body = request_json(f"{API_BASE}/admin/notice", method="POST", payload=payload, admin=True)
    if code == 200:
        print(f"\n[Saved] Notice sent! ID: {body.get('id')}")
    else:
        print(f"\n[Error] HTTP {code}: {body}")


def menu_service():
    while True:
        print("\n=== MENU SERVICE ===")
        print("1. Menu Change")
        print("2. Notice")
        print("0. Back")
        choice = input("Select option: ").strip()
        if choice == "1":
            menu_change_flow()
        elif choice == "2":
            notice_flow()
        elif choice == "0":
            return
        else:
            print("Invalid option.")


def counter_service():
    while True:
        print("\n=== COUNTER SERVICE ===")
        print("1. Start Meal Counter")
        print("2. Close Meal Counter")
        print("3. View Live Counter Status")
        print("0. Back")
        choice = input("Select option: ").strip()
        if choice == "1":
            meal = input(f"Meal ({'/'.join(MEALS)}): ").strip().lower()
            if meal not in MEALS:
                print("Invalid meal.")
                continue
            payload = {
                "hostel_id": DEFAULT_HOSTEL,
                "meal": meal,
                "started_by": "mess_admin_cli",
            }
            code, body = request_json(
                f"{API_BASE}/admin/counter/start", method="POST", payload=payload, admin=True
            )
            print(f"\n[Start Counter] HTTP {code}: {json.dumps(body, indent=2)}")
        elif choice == "2":
            counter_id = input("Counter ID to close: ").strip()
            if not counter_id:
                print("Counter ID is required.")
                continue
            payload = {
                "counter_id": counter_id,
                "hostel_id": DEFAULT_HOSTEL,
                "closed_by": "mess_admin_cli",
            }
            code, body = request_json(
                f"{API_BASE}/admin/counter/close", method="POST", payload=payload, admin=True
            )
            print(f"\n[Close Counter] HTTP {code}: {json.dumps(body, indent=2)}")
        elif choice == "3":
            code, body = request_json(f"{CDN_BASE}/meal_status.json")
            print(f"\n[Counter Status] HTTP {code}: {json.dumps(body, indent=2)}")
        elif choice == "0":
            return
        else:
            print("Invalid option.")


def seed_srm_menu():
    if not MENU_SEED_FILE.exists():
        print(f"Seed file not found: {MENU_SEED_FILE}")
        return
    data = json.loads(MENU_SEED_FILE.read_text(encoding="utf-8"))
    hostel_id = data.get("hostel_id", DEFAULT_HOSTEL)
    weekly = data.get("weekly", {})
    total = sum(len(m) for m in weekly.values())
    done = 0
    print(f"\nUploading {total} meal slots for {hostel_id}...")
    for day, meals in weekly.items():
        for meal, items in meals.items():
            payload = {
                "hostel_id": hostel_id,
                "mode": "permanent",
                "weekday": day,
                "meal": meal,
                "items": items,
                "updated_by": "mess_admin_cli",
            }
            code, body = request_json(f"{API_BASE}/admin/menu", method="POST", payload=payload, admin=True)
            done += 1
            status = "OK" if code == 200 else f"ERR {code}: {body}"
            print(f"  [{done:2d}/{total}] {day:9s} {meal:9s} -> {status}")


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--seed":
        seed_srm_menu()
        return

    while True:
        print("\n=== MESS ADMIN PORTAL ===")
        print("1. Menu Service")
        print("2. Counter Service")
        print("0. Exit")
        choice = input("Select option: ").strip()
        if choice == "1":
            menu_service()
        elif choice == "2":
            counter_service()
        elif choice == "0":
            print("Bye.")
            break
        else:
            print("Invalid option.")


if __name__ == "__main__":
    main()
