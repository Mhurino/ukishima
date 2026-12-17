#!/usr/bin/env python3
"""Conditional, conflict-safe CalDAV item deletion for Ukishima.

Input: one JSON object on stdin. The app password is never placed in argv or
written to disk. A recurring VEVENT/VTODO removes only the requested instance
by adding EXDATE; an ordinary item removes only its component, preserving any
other components stored in the same VCALENDAR resource.
"""
from __future__ import annotations

import base64
import json
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

USER_AGENT = "Ukishima-Calendar/1.0"
ACCEPT = "text/calendar, application/xml, text/xml, */*"
DELETEABLE = {"VEVENT", "VTODO", "VJOURNAL"}
CALENDAR_COMPONENTS = {"VEVENT", "VTODO", "VJOURNAL", "VFREEBUSY"}


def emit(value: dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(value, ensure_ascii=False, separators=(",", ":")))
    sys.stdout.flush()


def origin_key(url: str) -> tuple[str, str, int]:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme.lower() != "https" or not parsed.hostname:
        raise ValueError("Il server CalDAV deve usare HTTPS.")
    if parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise ValueError("L'indirizzo della risorsa CalDAV contiene parti non ammesse.")
    return parsed.scheme.lower(), parsed.hostname.lower(), parsed.port or 443


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        # Never forward an Authorization header to a redirect target.
        return None


def request(url: str, method: str, headers: dict[str, str], body: bytes | None = None):
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    opener = urllib.request.build_opener(NoRedirect())
    try:
        with opener.open(req, timeout=25) as response:
            return int(response.status), dict(response.headers.items()), response.read()
    except urllib.error.HTTPError as exc:
        try:
            payload = exc.read()
        except Exception:
            payload = b""
        return int(exc.code), dict(exc.headers.items()) if exc.headers else {}, payload
    except Exception as exc:
        raise RuntimeError(type(exc).__name__) from exc


def unfold_ics(text: str) -> list[str]:
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    physical = normalized.split("\n")
    lines: list[str] = []
    for line in physical:
        if line.startswith((" ", "\t")) and lines:
            lines[-1] += line[1:]
        else:
            lines.append(line)
    while lines and lines[-1] == "":
        lines.pop()
    return lines


def top_components(lines: list[str]) -> list[tuple[int, int, str]]:
    stack: list[str] = []
    blocks: list[tuple[int, int, str]] = []
    current_start: int | None = None
    current_name = ""
    for index, line in enumerate(lines):
        upper = line.upper()
        if upper.startswith("BEGIN:"):
            name = line.split(":", 1)[1].strip().upper()
            if len(stack) == 1 and stack[0] == "VCALENDAR":
                current_start = index
                current_name = name
            stack.append(name)
        elif upper.startswith("END:"):
            name = line.split(":", 1)[1].strip().upper()
            if stack and stack[-1] == name:
                stack.pop()
                if len(stack) == 1 and stack[0] == "VCALENDAR" and current_start is not None:
                    blocks.append((current_start, index, current_name))
                    current_start = None
                    current_name = ""
    return blocks


def split_content_line(line: str) -> tuple[str, str, dict[str, str]] | None:
    quoted = False
    colon = -1
    for index, char in enumerate(line):
        if char == '"':
            quoted = not quoted
        elif char == ":" and not quoted:
            colon = index
            break
    if colon <= 0:
        return None
    left = line[:colon]
    value = line[colon + 1:]
    parts = left.split(";")
    name = parts[0].split(".")[-1].upper()
    params: dict[str, str] = {}
    for part in parts[1:]:
        if "=" not in part:
            continue
        key, val = part.split("=", 1)
        params[key.upper()] = val.strip().strip('"')
    return name, value, params


def direct_properties(block_lines: list[str]) -> list[tuple[str, str, dict[str, str]]]:
    properties: list[tuple[str, str, dict[str, str]]] = []
    depth = 0
    for line in block_lines:
        upper = line.upper()
        if upper.startswith("BEGIN:"):
            depth += 1
            continue
        if upper.startswith("END:"):
            depth -= 1
            continue
        if depth == 1:
            parsed = split_content_line(line)
            if parsed:
                properties.append(parsed)
    return properties


def prop_values(props: list[tuple[str, str, dict[str, str]]], name: str) -> list[tuple[str, dict[str, str]]]:
    return [(value, params) for prop, value, params in props if prop == name]


def fold_line(line: str) -> str:
    raw = line.encode("utf-8")
    pieces: list[bytes] = []
    first = True
    while len(raw) > (75 if first else 74):
        limit = 75 if first else 74
        cut = limit
        while cut > 0 and cut < len(raw) and (raw[cut] & 0xC0) == 0x80:
            cut -= 1
        if cut <= 0:
            cut = limit
        pieces.append(raw[:cut])
        raw = raw[cut:]
        first = False
    pieces.append(raw)
    return "\r\n ".join(piece.decode("utf-8") for piece in pieces)


def exdate_line(recurrence_id: str, recurrence_params: dict[str, str], start_params: dict[str, str]) -> str:
    value = str(recurrence_id or "").strip()
    if not value:
        raise ValueError("Non riesco a identificare la data dell'occorrenza da eliminare.")
    params = dict(start_params)
    params.update(recurrence_params or {})
    if value.upper().endswith("Z"):
        params.pop("TZID", None)
    ordered = []
    if params.get("VALUE", "").upper() == "DATE" or re.fullmatch(r"\d{8}", value):
        ordered.append("VALUE=DATE")
    elif params.get("TZID"):
        ordered.append("TZID=" + params["TZID"])
    return "EXDATE" + (";" + ";".join(ordered) if ordered else "") + ":" + value


def same_etag(a: str, b: str) -> bool:
    return str(a or "").strip() == str(b or "").strip() and bool(str(a or "").strip())


def mutate_calendar(text: str, component_type: str, uid: str,
                    recurrence_id: str = "", recurrence_params: dict[str, str] | None = None,
                    start_raw: str = "") -> tuple[str | None, str]:
    """Return (new calendar text or None for DELETE, action description)."""
    lines = unfold_ics(text)
    blocks = top_components(lines)
    if not any(line.upper() == "BEGIN:VCALENDAR" for line in lines):
        raise ValueError("La risorsa scaricata non è un VCALENDAR valido.")
    component_type = component_type.upper()
    if component_type not in DELETEABLE:
        raise ValueError("Questo tipo di componente non può essere eliminato da questa schermata.")
    matching = []
    for begin, end, name in blocks:
        if name != component_type:
            continue
        props = direct_properties(lines[begin:end + 1])
        ids = [value for prop, value, _params in props if prop == "UID"]
        if ids and ids[0] == uid:
            matching.append((begin, end, name, props))
    if not matching:
        raise ValueError("L'elemento non è più presente nella risorsa Nextcloud. Aggiorna il calendario.")

    masters = [entry for entry in matching
               if not prop_values(entry[3], "RECURRENCE-ID")
               and (prop_values(entry[3], "RRULE") or prop_values(entry[3], "RDATE"))]
    selected_recurrence = str(recurrence_id or start_raw or "").strip()
    if masters and component_type in {"VEVENT", "VTODO"}:
        master = masters[0]
        master_props = master[3]
        start_props = prop_values(master_props, "DTSTART")
        if not selected_recurrence:
            selected_recurrence = start_props[0][0] if start_props else ""
        if not selected_recurrence:
            raise ValueError("La serie ricorrente non contiene una data iniziale valida.")
        start_params = start_props[0][1] if start_props else {}
        new_exdate = exdate_line(selected_recurrence, recurrence_params or {}, start_params)
        for value, _params in prop_values(master_props, "EXDATE"):
            if selected_recurrence in [part.strip() for part in value.split(",")]:
                return text, "already-excluded"
        remove_ranges: set[int] = set()
        _master_begin, master_end, _master_name, _ = master
        for begin, end, _name, props in matching:
            recids = prop_values(props, "RECURRENCE-ID")
            if recids and recids[0][0] == selected_recurrence:
                remove_ranges.update(range(begin, end + 1))
        output: list[str] = []
        for index, line in enumerate(lines):
            if index in remove_ranges:
                continue
            if index == master_end:
                output.append(new_exdate)
            output.append(line)
        return "\r\n".join(fold_line(line) for line in output) + "\r\n", "excluded-occurrence"

    if any(prop_values(entry[3], "RECURRENCE-ID") for entry in matching):
        raise ValueError("Questa occorrenza è un'eccezione separata della serie. Non la elimino senza poter aggiornare la serie principale.")
    remove_ranges: set[int] = set()
    for begin, end, _name, _props in matching:
        remove_ranges.update(range(begin, end + 1))
    remaining = [line for index, line in enumerate(lines) if index not in remove_ranges]
    remaining_types = {name for _begin, _end, name in top_components(remaining)}
    if not (remaining_types & CALENDAR_COMPONENTS):
        return None, "deleted-resource"
    return "\r\n".join(fold_line(line) for line in remaining) + "\r\n", "deleted-component"


def main() -> int:
    try:
        data = json.load(sys.stdin)
        url = str(data.get("url") or "")
        server_origin = str(data.get("serverOrigin") or "")
        username = str(data.get("username") or "")
        password = str(data.get("password") or "")
        etag = str(data.get("etag") or "").strip()
        uid = str(data.get("uid") or "")
        component_type = str(data.get("componentType") or "VEVENT").upper()
        recurrence_id = str(data.get("recurrenceId") or "")
        start_raw = str(data.get("startRaw") or "")
        recurrence_params = data.get("recurrenceIdParams")
        if not isinstance(recurrence_params, dict):
            recurrence_params = {}
        if not url or not server_origin or not username or not password or not etag or not uid:
            raise ValueError("Richiesta di cancellazione incompleta: manca URL, ETag, UID o credenziale.")
        if origin_key(url) != origin_key(server_origin):
            raise ValueError("La risorsa da eliminare non appartiene al server Nextcloud autenticato.")
        if component_type not in DELETEABLE:
            raise ValueError("La cancellazione di questo tipo di componente non è supportata.")
        token = base64.b64encode((username + ":" + password).encode("utf-8")).decode("ascii")
        common_headers = {"Authorization": "Basic " + token, "User-Agent": USER_AGENT, "Accept": ACCEPT}
        try:
            get_status, get_headers, payload = request(url, "GET", common_headers)
        except RuntimeError as exc:
            emit({"status": 0, "action": "", "message": "", "error": "Errore di rete leggendo la risorsa CalDAV: " + str(exc)})
            return 0
        if get_status == 404:
            emit({"status": 404, "action": "", "message": "", "error": "L'elemento non esiste più su Nextcloud. Aggiorna il calendario."})
            return 0
        if get_status != 200:
            emit({"status": get_status, "action": "", "message": "", "error": "Nextcloud ha rifiutato la lettura della risorsa (HTTP " + str(get_status) + ")."})
            return 0
        current_etag = str(next((value for key, value in get_headers.items() if key.lower() == "etag"), "")).strip()
        if not same_etag(current_etag, etag):
            emit({"status": 412, "action": "", "message": "", "error": "L'elemento è stato modificato su un altro dispositivo. Non l'ho cancellato: aggiorna il calendario e riprova."})
            return 0
        try:
            calendar_text = payload.decode("utf-8-sig")
        except UnicodeDecodeError:
            raise ValueError("La risorsa iCalendar non è codificata in UTF-8; cancellazione annullata.")
        new_text, action = mutate_calendar(calendar_text, component_type, uid,
                                          recurrence_id, recurrence_params, start_raw)
        if action == "already-excluded":
            emit({"status": 204, "action": action, "message": "Questa occorrenza era già esclusa dalla serie.", "error": ""})
            return 0
        if new_text is None:
            method = "DELETE"
            body = None
            headers = dict(common_headers)
            headers["If-Match"] = current_etag
        else:
            method = "PUT"
            body = new_text.encode("utf-8")
            headers = dict(common_headers)
            headers["Content-Type"] = "text/calendar; charset=utf-8"
            headers["If-Match"] = current_etag
        try:
            status, _headers, _response_body = request(url, method, headers, body)
        except RuntimeError as exc:
            emit({"status": 0, "action": action, "message": "", "error": "Errore di rete durante la cancellazione CalDAV: " + str(exc)})
            return 0
        if status in (200, 201, 202, 204):
            messages = {
                "excluded-occurrence": "Ho rimosso soltanto questa occorrenza. Le altre date della serie restano su Nextcloud.",
                "deleted-component": "Elemento eliminato da Nextcloud.",
                "deleted-resource": "Elemento eliminato da Nextcloud.",
                "already-excluded": "Questa occorrenza era già esclusa dalla serie.",
            }
            emit({"status": status, "action": action, "message": messages.get(action, "Elemento eliminato da Nextcloud."), "error": ""})
        elif status == 412:
            emit({"status": status, "action": action, "message": "", "error": "Conflitto: l'elemento è cambiato durante la cancellazione. Nessuna modifica applicata."})
        elif status == 401:
            emit({"status": status, "action": action, "message": "", "error": "Nextcloud ha rifiutato la credenziale (HTTP 401). Ricollega il calendario."})
        elif status in (403, 405):
            emit({"status": status, "action": action, "message": "", "error": "Non hai i permessi per modificare questa risorsa su Nextcloud (HTTP " + str(status) + ")."})
        elif status in (301, 302, 307, 308):
            emit({"status": status, "action": action, "message": "", "error": "Nextcloud ha richiesto un reindirizzamento. Per sicurezza la credenziale non è stata inoltrata."})
        else:
            emit({"status": status, "action": action, "message": "", "error": "La cancellazione CalDAV è fallita (HTTP " + str(status) + ")."})
        return 0
    except Exception as exc:
        message = str(exc) if isinstance(exc, ValueError) else "Errore interno nel trasporto di cancellazione: " + type(exc).__name__
        emit({"status": 0, "action": "", "message": "", "error": message})
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
