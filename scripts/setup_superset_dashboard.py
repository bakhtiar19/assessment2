"""Provision ClickHouse dataset, 4 required charts, and dashboard in Apache Superset via REST API."""
import json
import os
import sqlite3
import uuid
import requests


def main() -> None:
    base_url = f"http://localhost:{os.environ.get('SUPERSET_PORT', '8088')}"
    username = os.environ.get("SUPERSET_ADMIN_USER", "admin")
    password = os.environ["SUPERSET_ADMIN_PASSWORD"]

    session = requests.Session()
    # 1. Login to get JWT access token + CSRF token
    login_resp = session.post(
        f"{base_url}/api/v1/security/login",
        json={"username": username, "password": password, "provider": "db", "refresh": True},
        timeout=15,
    )
    login_resp.raise_for_status()
    access_token = login_resp.json()["access_token"]
    session.headers.update({"Authorization": f"Bearer {access_token}"})

    csrf_resp = session.get(f"{base_url}/api/v1/security/csrf_token/", timeout=15)
    csrf_resp.raise_for_status()
    session.headers.update({"X-CSRFToken": csrf_resp.json()["result"], "Referer": base_url})

    # 2. Find ClickHouse database id
    dbs = session.get(f"{base_url}/api/v1/database/", timeout=15).json()["result"]
    ch_db = next((d for d in dbs if "clickhouse" in d["database_name"].lower()), None)
    if not ch_db:
        raise RuntimeError("ClickHouse database connection not found in Superset.")
    db_id = ch_db["id"]

    # 3. Create or reuse dataset ssb_serving.obt_sales_analytics
    datasets = session.get(f"{base_url}/api/v1/dataset/", timeout=15).json()["result"]
    ds = next((d for d in datasets if d["table_name"] == "obt_sales_analytics"), None)
    if not ds:
        ds_resp = session.post(
            f"{base_url}/api/v1/dataset/",
            json={"database": db_id, "schema": "ssb_serving", "table_name": "obt_sales_analytics"},
            timeout=15,
        )
        ds_resp.raise_for_status()
        ds_id = ds_resp.json()["id"]
    else:
        ds_id = ds["id"]
    print(f"Using Superset dataset id={ds_id} (ssb_serving.obt_sales_analytics)")

    # 4. Create 4 charts covering Task 6 requirements
    existing_charts_resp = session.get(f"{base_url}/api/v1/chart/", timeout=15)
    existing_charts_resp.raise_for_status()
    existing_charts = {c["slice_name"]: c["id"] for c in existing_charts_resp.json().get("result", [])}

    def create_chart(slice_name: str, viz_type: str, params: dict) -> int:
        params["datasource"] = f"{ds_id}__table"
        params["viz_type"] = viz_type
        payload = {
            "slice_name": slice_name,
            "viz_type": viz_type,
            "datasource_id": ds_id,
            "datasource_type": "table",
            "params": json.dumps(params),
        }
        if slice_name in existing_charts:
            cid = existing_charts[slice_name]
            resp = session.put(f"{base_url}/api/v1/chart/{cid}", json=payload, timeout=15)
            if not resp.ok:
                raise RuntimeError(f"Chart update '{slice_name}' failed ({resp.status_code}): {resp.text}")
            return cid
        resp = session.post(f"{base_url}/api/v1/chart/", json=payload, timeout=15)
        if not resp.ok:
            raise RuntimeError(f"Chart '{slice_name}' failed ({resp.status_code}): {resp.text}")
        return resp.json()["id"]

    c_kpi = create_chart(
        "KPI Summary (Revenue, COGS, Gross Profit, Margin %)",
        "table",
        {
            "query_mode": "aggregate",
            "groupby": [],
            "metrics": [
                {"expressionType": "SQL", "sqlExpression": "SUM(revenue)", "label": "Total Revenue"},
                {"expressionType": "SQL", "sqlExpression": "SUM(cogs)", "label": "Total COGS"},
                {"expressionType": "SQL", "sqlExpression": "SUM(gross_profit)", "label": "Gross Profit"},
                {
                    "expressionType": "SQL",
                    "sqlExpression": "ROUND(toFloat64(SUM(gross_profit)) / NULLIF(toFloat64(SUM(revenue)), 0) * 100, 2)",
                    "label": "Gross Margin (%)",
                },
                {"expressionType": "SQL", "sqlExpression": "SUM(qty)", "label": "Total Qty"},
            ],
            "row_limit": 10,
        },
    )

    c_outlet = create_chart(
        "Performa Outlet (Revenue & Gross Profit)",
        "echarts_timeseries_bar",
        {
            "x_axis": "outlet_name",
            "metrics": [
                {"expressionType": "SQL", "sqlExpression": "SUM(revenue)", "label": "Revenue"},
                {"expressionType": "SQL", "sqlExpression": "SUM(gross_profit)", "label": "Gross Profit"},
            ],
            "orderby": [[{"expressionType": "SQL", "sqlExpression": "SUM(revenue)"}, False]],
            "row_limit": 20,
        },
    )

    c_menu = create_chart(
        "Performa Menu (Top 10 Revenue)",
        "echarts_timeseries_bar",
        {
            "x_axis": "menu_name",
            "metrics": [
                {"expressionType": "SQL", "sqlExpression": "SUM(revenue)", "label": "Revenue"},
                {"expressionType": "SQL", "sqlExpression": "SUM(gross_profit)", "label": "Gross Profit"},
            ],
            "orderby": [[{"expressionType": "SQL", "sqlExpression": "SUM(revenue)"}, False]],
            "row_limit": 10,
        },
    )

    c_trend = create_chart(
        "Tren Penjualan Harian (Revenue & Gross Profit)",
        "echarts_timeseries_line",
        {
            "x_axis": "transaction_date",
            "time_grain_sqla": "P1D",
            "metrics": [
                {"expressionType": "SQL", "sqlExpression": "SUM(revenue)", "label": "Revenue"},
                {"expressionType": "SQL", "sqlExpression": "SUM(gross_profit)", "label": "Gross Profit"},
            ],
            "row_limit": 1000,
        },
    )

    # 5. Create or reuse Dashboard, link charts FIRST, then apply clean 3-row position_json with chart UUIDs
    dashboards = session.get(f"{base_url}/api/v1/dashboard/", timeout=15).json()["result"]
    dash = next((d for d in dashboards if d["dashboard_title"] == "SSB Sales Analytics"), None)
    if not dash:
        dash_resp = session.post(
            f"{base_url}/api/v1/dashboard/",
            json={"dashboard_title": "SSB Sales Analytics", "published": True},
            timeout=15,
        )
        dash_resp.raise_for_status()
        dash_id = dash_resp.json()["id"]
    else:
        dash_id = dash["id"]

    for cid in (c_kpi, c_outlet, c_menu, c_trend):
        session.put(f"{base_url}/api/v1/chart/{cid}", json={"dashboards": [dash_id]}, timeout=15).raise_for_status()

    con = sqlite3.connect("/app/superset_home/superset.db")
    chart_uuids = {
        row[0]: (str(uuid.UUID(bytes=row[1])) if isinstance(row[1], bytes) else str(uuid.UUID(str(row[1]))))
        for row in con.execute("SELECT id, uuid FROM slices").fetchall()
    }
    con.close()

    position = {
        "DASHBOARD_VERSION_KEY": "v2",
        "ROOT_ID": {"type": "ROOT", "id": "ROOT_ID", "children": ["GRID_ID"]},
        "GRID_ID": {"type": "GRID", "id": "GRID_ID", "children": ["ROW-1", "ROW-2", "ROW-3"], "parents": ["ROOT_ID"]},
        "ROW-1": {"type": "ROW", "id": "ROW-1", "children": ["CHART-KPI"], "parents": ["ROOT_ID", "GRID_ID"], "meta": {"background": "BACKGROUND_TRANSPARENT"}},
        "ROW-2": {"type": "ROW", "id": "ROW-2", "children": ["CHART-OUTLET", "CHART-MENU"], "parents": ["ROOT_ID", "GRID_ID"], "meta": {"background": "BACKGROUND_TRANSPARENT"}},
        "ROW-3": {"type": "ROW", "id": "ROW-3", "children": ["CHART-TREND"], "parents": ["ROOT_ID", "GRID_ID"], "meta": {"background": "BACKGROUND_TRANSPARENT"}},
        "CHART-KPI": {
            "type": "CHART",
            "id": "CHART-KPI",
            "children": [],
            "parents": ["ROOT_ID", "GRID_ID", "ROW-1"],
            "meta": {"chartId": c_kpi, "uuid": chart_uuids[c_kpi], "sliceName": "KPI Summary (Revenue, COGS, Gross Profit, Margin %)", "width": 12, "height": 25},
        },
        "CHART-OUTLET": {
            "type": "CHART",
            "id": "CHART-OUTLET",
            "children": [],
            "parents": ["ROOT_ID", "GRID_ID", "ROW-2"],
            "meta": {"chartId": c_outlet, "uuid": chart_uuids[c_outlet], "sliceName": "Performa Outlet (Revenue & Gross Profit)", "width": 6, "height": 50},
        },
        "CHART-MENU": {
            "type": "CHART",
            "id": "CHART-MENU",
            "children": [],
            "parents": ["ROOT_ID", "GRID_ID", "ROW-2"],
            "meta": {"chartId": c_menu, "uuid": chart_uuids[c_menu], "sliceName": "Performa Menu (Top 10 Revenue)", "width": 6, "height": 50},
        },
        "CHART-TREND": {
            "type": "CHART",
            "id": "CHART-TREND",
            "children": [],
            "parents": ["ROOT_ID", "GRID_ID", "ROW-3"],
            "meta": {"chartId": c_trend, "uuid": chart_uuids[c_trend], "sliceName": "Tren Penjualan Harian (Revenue & Gross Profit)", "width": 12, "height": 50},
        },
    }

    session.put(
        f"{base_url}/api/v1/dashboard/{dash_id}",
        json={"position_json": json.dumps(position), "published": True},
        timeout=15,
    ).raise_for_status()

    print(f"Dashboard ready: {base_url}/superset/dashboard/{dash_id}/ (charts: {c_kpi}, {c_outlet}, {c_menu}, {c_trend})")


if __name__ == "__main__":
    main()
