package main

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

type corridorReply func(*http.Request) (*http.Response, error)

func (f corridorReply) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
func TestDatedCorridor(t *testing.T) {
	ctx := context.Background()
	station := url.Values{"station": {"2700000"}, "day": {"2027-01-05"}}
	r, err := corridorRequest(ctx, station)
	if err != nil || r.URL.Host != "bilet.railways.kz" || r.URL.Query().Get("station_schedule_form[date]") != "05-01-2027" || r.Method != "GET" {
		t.Fatal("board fields")
	}
	station.Set("train", "001Х")
	station.Set("time", "18:45:00")
	r, err = corridorRequest(ctx, station)
	if err != nil || r.URL.Path != "/api/v1/ktj/train/route/html" || r.Method != "POST" {
		t.Fatal("route request")
	}
	if err = r.ParseForm(); err != nil || r.Form.Get("trainNumber") != "001Х" || r.Form.Get("date") != "2027-01-05 18:45:00" {
		t.Fatal("route fields")
	}
	for _, bad := range []string{"day=2027-02-29&station=2700000", "day=2027-01-01&station=2700000&station=2100000",
		"station=2700000&day=2027-02-22&train=001X&time=18:45:00", "station=2700000&day=2027-02-22&train=001Х&time=24:00:00"} {
		q, _ := url.ParseQuery(bad)
		if _, err := corridorRequest(ctx, q); err == nil {
			t.Error("accepted invalid schedule")
		}
	}
	old := corridorHTTP
	defer func() { corridorHTTP = old }()
	for _, c := range []struct{ status, size, expect int }{{200, 770, 200}, {200, 1500001, 502}, {403, 33, 403}, {429, 23, 429}, {302, 77, 502}} {
		corridorHTTP = &http.Client{Transport: corridorReply(func(r *http.Request) (*http.Response, error) {
			return &http.Response{StatusCode: c.status, Body: io.NopCloser(strings.NewReader(strings.Repeat("x", c.size))), ContentLength: -1}, nil
		})}
		req := httptest.NewRequest("GET", "/corridor-query?"+station.Encode(), nil)
		req.Header.Set("X-Atlas-Board", "1")
		res := httptest.NewRecorder()
		corridorQuery(res, req)
		if res.Code != c.expect || res.Header().Get("Cache-Control") != "no-store" || (res.Code != 200 && res.Body.Len() != 0) {
			t.Fatal("unexpected response", res.Code)
		}
	}
}
