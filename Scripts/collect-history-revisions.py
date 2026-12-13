"""Collect pinned, published timetable sources from Chinese Wikipedia. Cache is local only.

No credentials. Read literal tables in the historic revision, never today's rendered templates.
Uses only MediaWiki API, at most two simultaneous queries. Re-running reuses the cache.
"""
import argparse
import concurrent.futures
import datetime
import hashlib
import json
import pathlib
import re
import subprocess

API="https://zh.wikipedia.org/w/api.php"
PAGES=("京九直通車","滬九直通車","T27/28次列车","Z19/20次列车","T109/110次列车","K19/20次列车")


def collect(cache,through,proxy=None):
    def fetch(title,year):
        day=min(through,f"{year}-12-31")
        stem=hashlib.sha256(title.encode()).hexdigest()[:12]+"-"+day+".json"
        p=cache/stem
        if p.exists():return
        args=["curl","-fsSL","--connect-timeout","7","--max-time","28","-A","RailwayAtlas-HistoricalSources/1.0 (public rail timetable archive)"]
        if proxy:args+=["--proxy",proxy]
        params=dict(action="query",format="json",prop="revisions",titles=title,redirects="1",
                    rvstart=day+"T23:59:59Z",rvlimit="1",rvprop="ids|timestamp|content",rvslots="main")
        args+=["-G",API]
        for k,v in params.items():args+=["--data-urlencode",k+"="+v]
        try:
            response=json.loads(subprocess.check_output(args))
            page=next(iter(response["query"]["pages"].values()))
            rev=(page.get("revisions") or [{}])[0]
            raw={"page":page["title"],"resourcePage":title,"asOf":day,"id":rev.get("revid"),
                 "timestamp":rev.get("timestamp"),"text":rev.get("slots",{}).get("main",{}).get("*","")}
            if raw["id"] and (not raw["text"] or raw["timestamp"][:10]>day):raise ValueError("unexpected revision")
            p.write_text(json.dumps(raw,ensure_ascii=False))
        except (ValueError,KeyError,subprocess.CalledProcessError) as exc:
            print(title,day,"not retrieved:",type(exc).__name__,flush=True)
    cache.mkdir(parents=True,exist_ok=True)
    jobs=[(p,y) for y in range(2010,int(through[:4])+1) for p in PAGES]
    with concurrent.futures.ThreadPoolExecutor(2) as ex:
        list(ex.map(lambda x:fetch(*x),jobs))


if __name__=="__main__":
    a=argparse.ArgumentParser(description=__doc__)
    a.add_argument("cache",type=pathlib.Path);a.add_argument("--through",required=True,type=datetime.date.fromisoformat)
    a.add_argument("--proxy");args=a.parse_args()
    collect(args.cache,args.through.isoformat(),args.proxy)
