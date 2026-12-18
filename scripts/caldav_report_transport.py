#!/usr/bin/env python3
"""One-shot CalDAV REPORT transport for Ukishima.

Input: one JSON object on stdin. Output: one JSON object on stdout.
The app password is received only through stdin; it is not placed in argv,
logs, or a file. This helper performs no background work and stores no data.
"""
import base64
import json
import sys
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

USER_AGENT = "Ukishima-Calendar/1.0"
ACCEPT = "application/xml, text/xml, */*"
def local_name(tag):
    return tag.rsplit("}", 1)[-1]


def first_text(node, wanted):
    for child in node.iter():
        if local_name(child.tag) == wanted:
            return "".join(child.itertext()).strip()
    return ""


def emit(value):
    sys.stdout.write(json.dumps(value, ensure_ascii=False, separators=(",", ":")))
    sys.stdout.flush()


def main():
    try:
        data = json.load(sys.stdin)
        url = str(data.get("url") or "")
        username = str(data.get("username") or "")
        password = str(data.get("password") or "")
        body = str(data.get("body") or "")
        depth = str(data.get("depth", 1))
        parsed = urllib.parse.urlsplit(url)
        if parsed.scheme.lower() != "https" or not parsed.netloc:
            emit({"status": 0, "responses": [], "error": "Invalid HTTPS CalDAV URL."})
            return 0
        if not username or not password or not body:
            emit({"status": 0, "responses": [], "error": "CalDAV request is missing required data."})
            return 0
        token = base64.b64encode((username + ":" + password).encode("utf-8")).decode("ascii")
        headers = {
            "Authorization": "Basic " + token,
            "User-Agent": USER_AGENT,
            "Accept": ACCEPT,
            "X-NC-CalDAV-Webcal-Caching": "On",
            "Content-Type": "application/xml; charset=utf-8",
            "Depth": depth,
        }
        request = urllib.request.Request(
            url, data=body.encode("utf-8"), headers=headers, method="REPORT"
        )
        try:
            response = urllib.request.urlopen(request, timeout=20)
            with response:
                status = int(response.status)
                payload = response.read()
        except urllib.error.HTTPError as exc:
            status = int(exc.code)
            payload = exc.read()
        except Exception as exc:
            emit({
                "status": 0,
                "responses": [],
                "error": "CalDAV REPORT network error: " + type(exc).__name__
            })
            return 0

        result = {"status": status, "responses": []}
        if status != 207:
            result["error"] = "CalDAV REPORT returned HTTP " + str(status) + "."
            emit(result)
            return 0
        try:
            root = ET.fromstring(payload)
        except ET.ParseError:
            result["error"] = "CalDAV REPORT returned invalid XML."
            emit(result)
            return 0

        for node in root.iter():
            if local_name(node.tag) != "response":
                continue
            href = first_text(node, "href")
            etag = first_text(node, "getetag")
            calendar_data = first_text(node, "calendar-data")
            result["responses"].append({
                "href": href,
                "etag": etag,
                "calendarData": calendar_data,
            })
        emit(result)
        return 0
    except Exception as exc:
        emit({"status": 0, "responses": [], "error": "CalDAV transport error: " + type(exc).__name__})
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
