#!/usr/bin/env python3
"""App Store Connect API로 사이역 Game Center 리더보드를 등록합니다.

기본값은 미리보기입니다. 실제 요청에는 --apply를 사용하세요.
--kind single(기본): 지역·노선별 상시 리더보드
--kind daily: 지역별 오늘의 10역 일일 반복 리더보드(한국 시간 0시 시작, 하루 단위)
--kind all: 둘 다
"""
from __future__ import annotations
import argparse, base64, json, os, sys, time, urllib.error, urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

# The v1 endpoint remains the compatible creation endpoint for classic
# leaderboards; v2 additionally requires an inline leaderboard version.
API_ROOT = "https://api.appstoreconnect.apple.com/v1"
DEFAULT_DATA = Path(__file__).resolve().parents[1] / "RememberSubway/Resources/transit_data.json"
PREFIX = "com.evolvingark.remembersubway.single"
DAILY_PREFIX = "com.evolvingark.remembersubway.daily"
# 앱의 DailyChallenge.epochDateKey(1회차)와 같은 날. 한국 시간 0시 = 전날 15:00 UTC.
DAILY_EPOCH_KST = "2026-12-15"
DAILY_REGION_NAMES_EN = {"capital": "Seoul Metro Area", "busan": "Busan", "daegu": "Daegu", "gwangju": "Gwangju", "daejeon": "Daejeon"}

def b64(value: bytes) -> str:
    return base64.urlsafe_b64encode(value).rstrip(b"=").decode("ascii")

def make_token(issuer: str, key_id: str, key_path: Path) -> str:
    try:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec
        from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
    except ImportError as exc:
        raise SystemExit("cryptography가 필요합니다. `python3 -m pip install cryptography`를 먼저 실행하세요.") from exc
    now = datetime.now(timezone.utc)
    header = b64(json.dumps({"alg":"ES256","kid":key_id,"typ":"JWT"}, separators=(",",":")).encode())
    payload = b64(json.dumps({"iss":issuer,"iat":int(now.timestamp()),"exp":int((now+timedelta(minutes=15)).timestamp()),"aud":"appstoreconnect-v1"}, separators=(",",":")).encode())
    der = serialization.load_pem_private_key(key_path.read_bytes(), password=None).sign(f"{header}.{payload}".encode(), ec.ECDSA(hashes.SHA256()))
    r, s = decode_dss_signature(der)
    return f"{header}.{payload}.{b64(r.to_bytes(32,'big') + s.to_bytes(32,'big'))}"

def component(value: str) -> str:
    return "".join(c.lower() if c.isalnum() else "_" for c in value)

def entries(catalog: dict, include_fallback: bool) -> list[dict]:
    regions = {r["id"]: r["name"] for r in catalog.get("regions", [])}
    result = ([{"id": f"{PREFIX}.v1", "name": "역순서 전체 기록", "name_en": "RememberSubway · All Scores"}] if include_fallback else [])
    for region in sorted(catalog.get("regions", []), key=lambda x: x.get("sortOrder", 0)):
        result.append({"id": f"{PREFIX}.region.{component(region['id'])}.v1", "name": f"{region['name']} 전체 기록", "name_en": f"{region['name']} · All Scores"})
    for line in sorted(catalog.get("lines", []), key=lambda x: (x.get("regionID", ""), x.get("sortOrder", 0))):
        result.append({"id": f"{PREFIX}.line.{component(line['id'])}.v1", "name": f"{regions.get(line['regionID'], '지역')} · {line['name']}", "name_en": f"{regions.get(line['regionID'], 'Region')} · {line['name']}"})
    return result

def kst_midnight_utc(date_key: str) -> str:
    """"yyyy-MM-dd"(한국 시간) 0시를 ASC API용 UTC 시각 문자열로 바꾼다."""
    start = datetime.strptime(date_key, "%Y-%m-%d").replace(tzinfo=timezone(timedelta(hours=9)))
    return start.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")

def daily_entries(catalog: dict, start_date_key: str) -> list[dict]:
    """지역별 오늘의 10역 리더보드. 앱의 GameCenterService.dailyLeaderboardID와 같은 ID를 만든다."""
    result = []
    for region in sorted(catalog.get("regions", []), key=lambda x: x.get("sortOrder", 0)):
        result.append({
            "id": f"{DAILY_PREFIX}.{component(region['id'])}.v1",
            "name": f"오늘의 10역 · {region['name']}",
            "name_en": f"Daily 10 · {DAILY_REGION_NAMES_EN.get(region['id'], region['name'])}",
            "description": "매일 같은 10문제로 겨루는 오늘의 순위예요.",
            "description_en": "Today's ranking for the same 10 daily questions.",
            "score_range_end": "1000",
            "recurrence": {
                "recurrenceStartDate": kst_midnight_utc(start_date_key),
                "recurrenceDuration": "PT24H",
                "recurrenceRule": "FREQ=DAILY;INTERVAL=1",
            },
        })
    return result

def create_body(detail_id: str, item: dict) -> dict:
    attributes = {
        "referenceName": item["name"][:40], "vendorIdentifier": item["id"], "defaultFormatter":"INTEGER",
        "submissionType":"BEST_SCORE", "scoreSortType":"DESC", "scoreRangeStart":"0", "scoreRangeEnd":item.get("score_range_end", "100000"),
        "visibility":"SHOW_FOR_ALL"}
    attributes.update(item.get("recurrence", {}))
    return {"data": {"type":"gameCenterLeaderboards", "attributes": attributes,
        "relationships":{"gameCenterDetail":{"data":{"type":"gameCenterDetails","id":detail_id}}}}}

def create(token: str, detail_id: str, item: dict) -> tuple[int, str]:
    body = create_body(detail_id, item)
    req = urllib.request.Request(f"{API_ROOT}/gameCenterLeaderboards", json.dumps(body).encode(), {"Authorization":f"Bearer {token}","Content-Type":"application/json","Accept":"application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as response: return response.status, response.read().decode()
    except urllib.error.HTTPError as error: return error.code, error.read().decode()

def list_leaderboards(token: str, detail_id: str) -> dict[str, str]:
    url = f"{API_ROOT}/gameCenterDetails/{detail_id}/gameCenterLeaderboards?limit=200"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}", "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as response:
        payload = json.loads(response.read().decode())
    return {item["attributes"].get("vendorIdentifier"): item["id"] for item in payload.get("data", [])}

def localize(token: str, leaderboard_id: str, locale: str, name: str, description: str | None = None) -> tuple[int, str]:
    description = description or ("역 이름을 맞혀 최고 점수에 도전하세요." if locale == "ko" else "Guess station names and reach the highest score.")
    body = {"data": {"type": "gameCenterLeaderboardLocalizations", "attributes": {
        "locale": locale, "name": name[:30], "description": description
    }, "relationships": {"gameCenterLeaderboard": {"data": {"type": "gameCenterLeaderboards", "id": leaderboard_id}}}}}
    req = urllib.request.Request(f"{API_ROOT}/gameCenterLeaderboardLocalizations", json.dumps(body, ensure_ascii=False).encode(), {"Authorization": f"Bearer {token}", "Content-Type": "application/json", "Accept": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as response: return response.status, response.read().decode()
    except urllib.error.HTTPError as error: return error.code, error.read().decode()

def localization_map(token: str, leaderboard_id: str) -> dict[str, tuple[str, str]]:
    req = urllib.request.Request(f"{API_ROOT}/gameCenterLeaderboards/{leaderboard_id}/localizations?limit=50", headers={"Authorization": f"Bearer {token}", "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as response:
        payload = json.loads(response.read().decode())
    return {item["attributes"].get("locale"): (item["id"], item["attributes"].get("name", "")) for item in payload.get("data", [])}

def update_localization(token: str, localization_id: str, locale: str, name: str) -> tuple[int, str]:
    body = {"data": {"type": "gameCenterLeaderboardLocalizations", "id": localization_id, "attributes": {"locale": locale, "name": name[:30]}}}
    req = urllib.request.Request(f"{API_ROOT}/gameCenterLeaderboardLocalizations/{localization_id}", json.dumps(body).encode(), {"Authorization": f"Bearer {token}", "Content-Type": "application/json", "Accept": "application/json"}, method="PATCH")
    try:
        with urllib.request.urlopen(req, timeout=30) as response: return response.status, response.read().decode()
    except urllib.error.HTTPError as error: return error.code, error.read().decode()

def main() -> int:
    parser = argparse.ArgumentParser(description="역순서 리더보드 일괄 등록")
    parser.add_argument("--apply", action="store_true", help="실제 생성 요청 전송")
    parser.add_argument("--data", type=Path, default=DEFAULT_DATA)
    parser.add_argument("--game-center-detail-id", default=os.getenv("ASC_GAME_CENTER_DETAIL_ID"))
    parser.add_argument("--include-fallback", action="store_true", help="호환용 전체 기록 ID 포함")
    parser.add_argument("--localize", action="store_true", help="한국어·영어 표시 제목도 등록")
    parser.add_argument("--kind", choices=("single", "daily", "all"), default="single", help="등록할 리더보드 종류")
    parser.add_argument("--daily-start", default=DAILY_EPOCH_KST, help="일일 리더보드 첫 회차 날짜(한국 시간 yyyy-MM-dd, 0시 시작)")
    parser.add_argument("--print-json", action="store_true", help="미리보기에서 생성 요청 본문도 출력")
    args = parser.parse_args()
    catalog = json.loads(args.data.read_text(encoding="utf-8"))
    items = (entries(catalog, args.include_fallback) if args.kind in ("single", "all") else []) \
        + (daily_entries(catalog, args.daily_start) if args.kind in ("daily", "all") else [])
    print(f"등록 대상: {len(items)}개")
    for item in items:
        suffix = f" (반복 {item['recurrence']['recurrenceDuration']}, 시작 {item['recurrence']['recurrenceStartDate']})" if "recurrence" in item else ""
        print(f"  {item['id']} — {item['name']} / {item['name_en']}{suffix}")
        if args.print_json and not args.apply:
            print(json.dumps(create_body(args.game_center_detail_id or "<GAME_CENTER_DETAIL_ID>", item), ensure_ascii=False, indent=2))
    if not args.apply:
        print("\n미리보기입니다. 실제 등록은 --apply를 추가하세요."); return 0
    values = {"ASC_ISSUER_ID":os.getenv("ASC_ISSUER_ID"),"ASC_KEY_ID":os.getenv("ASC_KEY_ID"),"ASC_PRIVATE_KEY_PATH":os.getenv("ASC_PRIVATE_KEY_PATH")}
    missing = [key for key, value in values.items() if not value] + ([] if args.game_center_detail_id else ["ASC_GAME_CENTER_DETAIL_ID"])
    if missing: print("필수 설정 누락: " + ", ".join(missing), file=sys.stderr); return 2
    token = make_token(values["ASC_ISSUER_ID"], values["ASC_KEY_ID"], Path(values["ASC_PRIVATE_KEY_PATH"]))
    existing = list_leaderboards(token, args.game_center_detail_id)
    for index, item in enumerate(items, 1):
        for attempt in range(3):
            status, response = create(token, args.game_center_detail_id, item)
            if status != 429 or attempt == 2: break
            time.sleep(2 ** attempt)
        if status == 201:
            leaderboard_id = json.loads(response)["data"]["id"]
            existing[item["id"]] = leaderboard_id
            print(f"[{index}/{len(items)}] 생성됨: {item['id']}")
        elif status == 409 and ("already" in response.lower() or "duplicate" in response.lower()):
            leaderboard_id = existing.get(item["id"])
            print(f"[{index}/{len(items)}] 이미 존재: {item['id']}")
        else: print(f"[{index}/{len(items)}] 실패 {status}: {response}", file=sys.stderr); continue
        if args.localize and leaderboard_id:
            current = localization_map(token, leaderboard_id)
            for locale, name, description in (("ko", item["name"], item.get("description")), ("en-US", item["name_en"], item.get("description_en"))):
                if locale in current:
                    if current[locale][1] == name: print(f"  현지화 확인: {locale}")
                    else:
                        code, detail = update_localization(token, current[locale][0], locale, name)
                        print(f"  현지화 수정: {locale} — {name}" if code == 200 else f"  현지화 수정 실패 {code}: {detail}", file=sys.stderr if code != 200 else sys.stdout)
                else:
                    code, detail = localize(token, leaderboard_id, locale, name, description)
                    if code == 201: print(f"  현지화 추가: {locale} — {name}")
                    else: print(f"  현지화 실패 {code}: {detail}", file=sys.stderr)
    return 0

if __name__ == "__main__": raise SystemExit(main())
