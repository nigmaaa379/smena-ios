"""Снимает JSON-ответы настоящего API бота для тестов декодирования SmenaKit.

    SMENA_BOT_DIR=../smena-bot python3 scripts/export-fixtures.py

Сервер поднимается в памяти с фиксированными часами, поэтому фикстуры воспроизводимы."""
import asyncio
import json
import os
import sys
from datetime import datetime, timedelta
from pathlib import Path

BOT = Path(os.environ.get("SMENA_BOT_DIR", "../smena-bot")).resolve()
KIT = Path(__file__).resolve().parents[1] / "SmenaKit"
OUT = KIT / "Tests" / "SmenaKitTests" / "Fixtures"
DEMO_META = KIT / "Sources" / "SmenaKit" / "Demo" / "DemoMeta.swift"
sys.path.insert(0, str(BOT))

from smena_bot.clock import FixedClock  # noqa: E402
from smena_bot.config import Settings  # noqa: E402
from smena_bot.db import Database  # noqa: E402
from smena_bot.services.container import Services  # noqa: E402
from tests.api_client import ApiClient  # noqa: E402
from tests.factories import SIMF, make_employer, make_shift, make_worker  # noqa: E402

NOW = datetime(2027, 6, 1, 9, 0)
WORKER, EMPLOYER, ADMIN = 100, 200, 999


async def main() -> None:
    db = Database(":memory:")
    await db.connect()
    clock = FixedClock(NOW)
    services = Services.build(db, clock, Settings(bot_token="x", admin_ids=frozenset({ADMIN})))
    api = await ApiClient.start(services)
    out: dict[str, object] = {}

    async def save(name: str, method: str, path: str, token=None, body=None, status=None):
        code, payload, _ = await api.request(method, path, token=token, json=body)
        assert status is None or code == status, (name, code, payload)
        out[name] = payload
        return payload

    await make_employer(services, user_id=EMPLOYER)
    await make_employer(services, user_id=300, verified=False, company_name="ИП Новиков")
    await make_worker(services, user_id=WORKER)
    await services.users.set_payout_bank(WORKER, "Т-Банк")
    login = await save("login_start", "POST", "/api/v1/auth/logins", status=201)
    await save("login_pending", "POST", f"/api/v1/auth/logins/{login['data']['id']}/session",
               body={"secret": login["data"]["secret"]}, status=202)
    await services.auth.approve(login["data"]["id"], WORKER)
    session = await save("login_session", "POST", f"/api/v1/auth/logins/{login['data']['id']}/session",
                         body={"secret": login["data"]["secret"]}, status=201)
    worker = session["data"]["access_token"]
    employer = await api.login(EMPLOYER)
    admin = await api.login(ADMIN)
    await save("meta", "GET", "/api/v1/meta", status=200)
    await save("me_worker", "GET", "/api/v1/me", token=worker, status=200)
    await save("me_unregistered", "GET", "/api/v1/me", token=await api.login(4242), status=200)
    first = await make_shift(services, pay=3000, slots=3)
    await make_shift(services, category="food", title="Официант", start=NOW + timedelta(days=2))
    await save("shifts_page", "GET", "/api/v1/shifts?limit=1", token=worker, status=200)
    booking = await save("booking", "POST", f"/api/v1/shifts/{first.id}/bookings", token=worker, status=201)
    await save("shift_detail", "GET", f"/api/v1/shifts/{first.id}", token=worker, status=200)
    await save("shift_owner", "GET", f"/api/v1/shifts/{first.id}", token=employer, status=200)
    await save("my_bookings", "GET", "/api/v1/me/bookings", token=worker, status=200)
    clock.set(first.starts_at)
    await save("check_in", "POST", f"/api/v1/bookings/{booking['data']['id']}/check-in",
               token=worker, body={"lat": SIMF[0], "lon": SIMF[1]}, status=200)
    await save("roster", "GET", f"/api/v1/shifts/{first.id}/bookings", token=employer, status=200)
    clock.set(first.ends_at)
    await save("confirm", "POST", f"/api/v1/bookings/{booking['data']['id']}/confirm", token=employer, status=200)
    await save("rating", "POST", f"/api/v1/bookings/{booking['data']['id']}/ratings", token=worker,
               body={"score": 5}, status=201)
    await save("earnings", "GET", "/api/v1/me/earnings", token=worker, status=200)
    await save("employer_shifts", "GET", "/api/v1/me/shifts?include_past=true", token=employer, status=200)
    late = await make_shift(services, start=first.ends_at + timedelta(hours=5))
    late_booking = await services.bookings.book(WORKER, late.id)
    await save("cancel_booking", "POST", f"/api/v1/bookings/{late_booking.id}/cancel", token=worker, status=200)
    spare = await make_shift(services, start=first.ends_at + timedelta(days=2))
    await save("cancel_shift", "POST", f"/api/v1/shifts/{spare.id}/cancel", token=employer, status=200)
    await save("admin_stats", "GET", "/api/v1/admin/stats", token=admin, status=200)
    await save("admin_employers", "GET", "/api/v1/admin/employers", token=admin, status=200)
    await save("admin_payouts", "GET", "/api/v1/admin/payouts", token=admin, status=200)
    await save("error_validation", "POST", "/api/v1/me/registration", token=await api.login(5555),
               body={"role": "worker", "consent": False}, status=422)
    await save("error_conflict", "POST", f"/api/v1/shifts/{first.id}/bookings", token=worker, status=409)
    await api.close()
    await db.close()
    OUT.mkdir(parents=True, exist_ok=True)
    for name, payload in out.items():
        (OUT / f"{name}.json").write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{len(out)} fixtures -> {OUT}")
    write_demo_meta(out["meta"]["data"])


def write_demo_meta(meta: dict) -> None:
    """Справочники демо-режима — та же копия ответа /meta, что и в фикстурах."""
    source = DEMO_META.read_text(encoding="utf-8")
    head, rest = source.split('static let json = #"""\n', 1)
    _, tail = rest.split('\n"""#', 1)
    meta = dict(meta, bot_username="nasmenu_bot")
    body = json.dumps(meta, ensure_ascii=False, indent=2)
    DEMO_META.write_text(head + 'static let json = #"""\n' + body + '\n"""#' + tail, encoding="utf-8")
    print(f"demo meta -> {DEMO_META}")


if __name__ == "__main__":
    asyncio.run(main())
