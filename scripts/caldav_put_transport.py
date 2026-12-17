#!/usr/bin/env python3
"""One-shot, conditional CalDAV PUT transport for Ukishima.

Reads one JSON request from stdin and emits one JSON response on stdout.
Credentials and event data are never placed in argv or persisted to disk.
"""
from __future__ import annotations

import datetime as dt
import json
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid

USER_AGENT = "Ukishima-Calendar/1.0"
ACCEPT = "text/calendar, application/xml, text/xml, */*"


def emit(value: dict) -> None:
    sys.stdout.write(json.dumps(value, ensure_ascii=False, separators=(",", ":")))
    sys.stdout.flush()


def origin_key(url: str) -> tuple[str, str, int]:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme.lower() != "https" or not parsed.hostname:
        raise ValueError("Il server CalDAV deve usare HTTPS.")
    if parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise ValueError("L'indirizzo CalDAV contiene parti non ammesse.")
    return (parsed.scheme.lower(), parsed.hostname.lower(), parsed.port or 443)


def parse_date(value: str) -> dt.date:
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", value or ""):
        raise ValueError("La data deve avere il formato YYYY-MM-DD.")
    try:
        return dt.date.fromisoformat(value)
    except ValueError as exc:
        raise ValueError("La data selezionata non è valida.") from exc


def parse_time(value: str) -> tuple[int, int]:
    match = re.fullmatch(r"(\d{1,2}):(\d{2})", value or "")
    if not match:
        raise ValueError("L'orario deve avere il formato HH:MM.")
    hour, minute = int(match.group(1)), int(match.group(2))
    if hour > 23 or minute > 59:
        raise ValueError("L'orario selezionato non è valido.")
    return hour, minute


def ics_escape(value: str) -> str:
    value = str(value or "").replace("\\", "\\\\")
    value = value.replace("\r\n", "\n").replace("\r", "\n")
    value = value.replace("\n", "\\n").replace(";", "\\;").replace(",", "\\,")
    return value


def fold_ics_line(line: str) -> str:
    """Fold to <=75 UTF-8 octets without splitting a multibyte character."""
    remaining = line.encode("utf-8")
    chunks: list[bytes] = []
    first = True
    while len(remaining) > (75 if first else 74):
        limit = 75 if first else 74
        cut = limit
        while cut > 0 and cut < len(remaining) and (remaining[cut] & 0xC0) == 0x80:
            cut -= 1
        if cut == 0:
            cut = limit
        chunks.append(remaining[:cut])
        remaining = remaining[cut:]
        first = False
    chunks.append(remaining)
    if not chunks:
        return ""
    return (b"\r\n ").join(chunks).decode("utf-8")


def local_as_utc(value: dt.datetime) -> str:
    # A naive datetime is interpreted in the desktop's configured local timezone.
    return value.astimezone(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")


def make_ics(event: dict) -> tuple[str, str]:
    title = str(event.get("title") or "").strip()
    if not title:
        raise ValueError("Inserisci il titolo dell'impegno.")
    if len(title) > 500:
        raise ValueError("Il titolo è troppo lungo (massimo 500 caratteri).")

    start_date = parse_date(str(event.get("date") or ""))
    end_date_text = str(event.get("endDate") or "").strip()
    end_date = parse_date(end_date_text) if end_date_text else None
    if end_date and end_date < start_date:
        raise ValueError("La data finale precede quella iniziale.")

    all_day = bool(event.get("allDay", True))
    start_time_text = str(event.get("time") or "").strip()
    end_time_text = str(event.get("endTime") or "").strip()
    recur = str(event.get("recur") or "").strip().lower()

    if recur not in ("", "month", "year"):
        raise ValueError("Tipo di ripetizione non supportato.")
    if recur and end_date:
        raise ValueError("Un impegno ricorrente non può avere un intervallo di più giorni.")

    uid = str(event.get("uid") or (uuid.uuid4().hex + "@ukishima"))
    if not re.fullmatch(r"[A-Za-z0-9._@+-]{8,180}", uid):
        raise ValueError("Identificativo dell'impegno non valido.")
    now_utc = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    lines = [
        "BEGIN:VCALENDAR",
        "PRODID:-//Ukishima//Nextcloud Calendar//EN",
        "VERSION:2.0",
        "CALSCALE:GREGORIAN",
        "BEGIN:VEVENT",
        "UID:" + uid,
        "DTSTAMP:" + now_utc,
    ]

    if all_day:
        lines.append("DTSTART;VALUE=DATE:" + start_date.strftime("%Y%m%d"))
        # The editor's endDate is inclusive; RFC 5545 DTEND is exclusive.
        exclusive_end = (end_date or start_date) + dt.timedelta(days=1)
        lines.append("DTEND;VALUE=DATE:" + exclusive_end.strftime("%Y%m%d"))
    else:
        if not start_time_text:
            raise ValueError("Inserisci l'orario iniziale oppure seleziona 'All day'.")
        sh, sm = parse_time(start_time_text)
        start_local = dt.datetime.combine(start_date, dt.time(sh, sm))
        # One-off events use UTC instants. Timed recurrences use floating local
        # wall time so a 17:00 monthly appointment stays at 17:00 across DST.
        start_value = start_local.strftime("%Y%m%dT%H%M%S") if recur else local_as_utc(start_local)
        lines.append("DTSTART:" + start_value)

        if end_date:
            if end_time_text:
                eh, em = parse_time(end_time_text)
                end_local = dt.datetime.combine(end_date, dt.time(eh, em))
            else:
                end_local = dt.datetime.combine(end_date + dt.timedelta(days=1), dt.time(0, 0))
            if end_local <= start_local:
                raise ValueError("La fine dell'impegno deve essere successiva all'inizio.")
            end_value = end_local.strftime("%Y%m%dT%H%M%S") if recur else local_as_utc(end_local)
            lines.append("DTEND:" + end_value)
        elif end_time_text:
            eh, em = parse_time(end_time_text)
            end_local = dt.datetime.combine(start_date, dt.time(eh, em))
            if end_local <= start_local:
                raise ValueError("L'orario finale deve essere successivo a quello iniziale.")
            end_value = end_local.strftime("%Y%m%dT%H%M%S") if recur else local_as_utc(end_local)
            lines.append("DTEND:" + end_value)

    if recur == "month":
        lines.append("RRULE:FREQ=MONTHLY;BYMONTHDAY=" + str(start_date.day))
    elif recur == "year":
        lines.append("RRULE:FREQ=YEARLY;BYMONTH=" + str(start_date.month) + ";BYMONTHDAY=" + str(start_date.day))

    lines.append("SUMMARY:" + ics_escape(title))
    categories = event.get("categories") or []
    if isinstance(categories, str):
        categories = [part.strip() for part in categories.split(",") if part.strip()]
    if isinstance(categories, list):
        safe_categories = [ics_escape(str(item).strip()) for item in categories if str(item).strip()]
        if safe_categories:
            lines.append("CATEGORIES:" + ",".join(safe_categories))
    lines.extend(["END:VEVENT", "END:VCALENDAR"])
    ics = "\r\n".join(fold_ics_line(line) for line in lines) + "\r\n"
    return uid, ics


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # Never forward a CalDAV credential to a redirect target.
        return None


def main() -> int:
    try:
        data = json.load(sys.stdin)
        collection_url = str(data.get("calendarUrl") or "")
        expected_origin = str(data.get("serverOrigin") or "")
        username = str(data.get("username") or "")
        password = str(data.get("password") or "")
        event = data.get("event") if isinstance(data.get("event"), dict) else {}

        if not collection_url or not expected_origin or not username or not password:
            raise ValueError("Richiesta di creazione incompleta.")
        if origin_key(collection_url) != origin_key(expected_origin):
            raise ValueError("La raccolta calendario non appartiene al server autenticato.")

        uid, ics = make_ics(event)
        file_name = urllib.parse.quote(uid + ".ics", safe="")
        target_url = collection_url.rstrip("/") + "/" + file_name
        if origin_key(target_url) != origin_key(expected_origin):
            raise ValueError("L'indirizzo della nuova risorsa non è sul server autenticato.")

        token = __import__("base64").b64encode((username + ":" + password).encode("utf-8")).decode("ascii")
        request = urllib.request.Request(
            target_url,
            data=ics.encode("utf-8"),
            headers={
                "Authorization": "Basic " + token,
                "User-Agent": USER_AGENT,
                "Accept": ACCEPT,
                "Content-Type": "text/calendar; charset=utf-8",
                "If-None-Match": "*",
            },
            method="PUT",
        )
        opener = urllib.request.build_opener(NoRedirect())
        try:
            with opener.open(request, timeout=25) as response:
                status = int(response.status)
                etag = str(response.headers.get("ETag") or "")
        except urllib.error.HTTPError as exc:
            status = int(exc.code)
            etag = str(exc.headers.get("ETag") or "") if exc.headers else ""
        except Exception as exc:
            emit({"status": 0, "uid": "", "etag": "", "error": "Errore di rete durante il salvataggio CalDAV: " + type(exc).__name__})
            return 0

        if status in (200, 201, 204):
            emit({"status": status, "uid": uid, "etag": etag, "error": ""})
        elif status == 401:
            emit({"status": status, "uid": "", "etag": "", "error": "Nextcloud ha rifiutato la credenziale (HTTP 401). Ricollega il calendario."})
        elif status in (403, 405):
            emit({"status": status, "uid": "", "etag": "", "error": "Nextcloud non consente la scrittura nel calendario Personale (HTTP " + str(status) + "). Verifica i permessi di modifica."})
        elif status == 412:
            emit({"status": status, "uid": "", "etag": "", "error": "Conflitto: la risorsa esiste già. Nessun evento è stato sovrascritto."})
        elif status in (301, 302, 307, 308):
            emit({"status": status, "uid": "", "etag": "", "error": "Nextcloud ha richiesto un reindirizzamento. Per sicurezza la credenziale non è stata inoltrata."})
        else:
            emit({"status": status, "uid": "", "etag": "", "error": "Il salvataggio CalDAV è fallito (HTTP " + str(status) + ")."})
        return 0
    except Exception as exc:
        emit({"status": 0, "uid": "", "etag": "", "error": str(exc) if isinstance(exc, ValueError) else "Errore nella preparazione dell'evento: " + type(exc).__name__})
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
