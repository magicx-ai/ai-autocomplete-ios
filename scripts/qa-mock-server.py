#!/usr/bin/env python3
"""Canned /suggest server for the SwiftUIDemo QA harness.

Scenario comes from the X-QA-Scenario header; the response depends on how many
completed_params the request carries: 0 -> the scenario's full pill set (the
client fills them from cached options without refetching), >= all -> one
continuation pill so the screenshot also shows an inline pill after the chips.
Telemetry (or any non-suggest path) gets a 204.
"""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SCENARIOS = {
    # Short options: several completed chips adjacent on one line.
    "adjacent": {
        "placeholder": "Create a",
        "pills": [
            ("task", "[type]", ["memo", "recap", "brief"]),
            ("urgency", "[urgency]", ["urgent", "casual", "formal"]),
            ("audience", "[audience]", ["sales", "execs", "leads"]),
        ],
        "next": ("when", "[when]", ["today", "tomorrow"]),
    },
    # Active pill whose option set is genuinely empty (dropdown-visibility
    # behavior differs by pill placement). Use with -QASelections 0.
    "noopts": {
        "placeholder": "Create a",
        "pills": [
            ("task", "[type]", []),
        ],
        "next": ("when", "[when]", ["today"]),
    },
    # A half-formed suggestion with empty text alongside a real one — the
    # empty-pill regression guard. Use with -QASelections 0.
    "emptypill": {
        "placeholder": "Create a",
        "pills": [
            ("task", "[type]", ["memo", "recap"]),
            ("audience", "", ["sales"]),
        ],
        "next": ("when", "[when]", ["today"]),
    },
    # Many medium-length params: fills 2-3 lines with chips, exercising
    # per-line geometry on later lines. Use with -QASelections 8.
    "many": {
        "placeholder": "Create a",
        "pills": [
            ("p1", "[p1]", ["marketing"]),
            ("p2", "[p2]", ["quarterly"]),
            ("p3", "[p3]", ["engineering"]),
            ("p4", "[p4]", ["operations"]),
            ("p5", "[p5]", ["finance"]),
            ("p6", "[p6]", ["product"]),
            ("p7", "[p7]", ["customers"]),
            ("p8", "[p8]", ["revenue"]),
        ],
        "next": ("when", "[when]", ["today"]),
    },
    # Four wrap-length options per pill, meant for `-QAColumns 2`: two tall
    # multiline rows sitting near the clamp boundary — the multi-column
    # re-edit repro (re-edit shows the middle param's cached options).
    "multicol": {
        "placeholder": "Draft a",
        "pills": [
            ("task", "[type]", [
                "quarterly performance review summary for leadership",
                "annual revenue breakdown with regional commentary",
                "engineering hiring plan for the next two quarters",
                "customer churn analysis with retention proposals",
            ]),
            ("audience", "[audience]", [
                "marketing leadership team and regional managers",
                "executive steering committee members only",
                "sales enablement and partner success leads",
                "board of directors quarterly review session",
            ]),
            ("detail", "[detail]", [
                "with regional revenue breakdowns included",
                "covering the trailing twelve month period",
                "highlighting risks and mitigation strategies",
                "with a competitor benchmarking appendix",
            ]),
        ],
        "next": ("when", "[when]", ["before Thursday standup", "after the offsite next week"]),
    },
    # Multi-column re-edit with SUPER long options on the middle (re-edit
    # target) pill only: at `-QAColumns 2` each option wraps to ~6-7 lines, so
    # the re-edit dropdown's 2 rows land near the `.above` clamp boundary while
    # the seeded input stays compact. Use with `-QAAbove 1 +reedit`.
    "multicolxl": {
        "placeholder": "Draft a",
        "pills": [
            ("task", "[type]", ["memo", "recap", "brief"]),
            ("audience", "[audience]", [
                "marketing leadership team and regional managers across all "
                "territories including the newly formed central region group",
                "executive steering committee members and their chiefs of staff "
                "plus the operating partners from the growth equity sponsor",
                "sales enablement and partner success leads together with the "
                "field engineering organization and solutions consultants",
                "board of directors quarterly review session attendees and the "
                "audit committee observers joining from the holding company",
            ]),
            ("detail", "[detail]", ["with charts", "plain text"]),
        ],
        "next": ("when", "[when]", ["today", "tomorrow"]),
    },
    # Long options: later params wrap onto the next line mid-chip.
    "wrap": {
        "placeholder": "Draft a",
        "pills": [
            ("task", "[type]", ["quarterly performance summary"]),
            ("audience", "[audience]", ["marketing leadership team"]),
            ("detail", "[detail]", ["with regional revenue breakdowns"]),
        ],
        "next": ("when", "[when]", ["before Thursday standup"]),
    },
}


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        if "suggest" not in self.path:
            self.send_response(204)
            self.end_headers()
            return
        try:
            body = json.loads(raw or b"{}")
        except json.JSONDecodeError:
            body = {}
        scenario = SCENARIOS.get(self.headers.get("X-QA-Scenario", "adjacent"), SCENARIOS["adjacent"])
        # X-QA-Option-Count N (from the harness's -QAOptionCount) overrides each
        # pill's option list with N synthetic options, so the dropdown row count
        # is driven from the launch args — e.g. to exercise maxVisibleOptionRows.
        count_hdr = self.headers.get("X-QA-Option-Count", "")
        option_count = int(count_hdr) if count_hdr.isdigit() and int(count_hdr) > 0 else None
        print(f"[mock] REQUEST BODY: {json.dumps(body)[:600]}", flush=True)
        done = len((body.get("data") or {}).get("completed_params") or [])
        suggestions = []
        if done == 0:
            suggestions.append({
                "parameter": "placeholder", "text": scenario["placeholder"],
                "required": True, "options": [],
            })
            pills = scenario["pills"]
        else:
            pills = scenario["pills"][done:] or [scenario["next"]]
        for (ptype, ptext, opts) in pills:
            if option_count is not None:
                opts = [f"option {i + 1:02d}" for i in range(option_count)]
            suggestions.append({
                "parameter": ptype, "text": ptext, "required": True,
                "options": [{"text": o, "parameter": ptype, "is_tappable": True} for o in opts],
            })
        payload = json.dumps({
            "data": {
                "raw_query": body.get("raw_query", ""),
                "input": [],
                "suggestions": suggestions,
                "is_ready": True,
            },
            "meta": {"schema_version": "1.0", "request_id": f"qa-{done}", "request_at": "2026-07-22T00:00:00Z"},
        }).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, fmt, *args):  # quiet
        print(f"[mock] {self.path} {args[1] if len(args) > 1 else ''}", flush=True)


if __name__ == "__main__":
    print("[mock] serving on 127.0.0.1:8999", flush=True)
    ThreadingHTTPServer(("127.0.0.1", 8999), Handler).serve_forever()
