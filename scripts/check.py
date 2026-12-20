"""Integration checks for the local mini-test lab. Run inside the VM."""
import argparse
import concurrent.futures
import http.client
import json
import os
import ssl
import statistics
import subprocess
import time
import uuid
from collections import Counter
from pathlib import Path
from urllib.parse import quote

state = Path(os.getenv("MINI_TEST_STATE", Path.home()/".local/share/mini-test"))
context = ssl.create_default_context(cafile=str(state/"ca/ca.crt"))


class Client:
    def __init__(self, edge=False):
        self.edge = edge
        self.cookie = ""

    def call(self, path, method="GET", data=None, expected=200):
        if self.edge:
            connection = http.client.HTTPSConnection("127.0.0.1", 8443, context=context, timeout=9)
        else:
            connection = http.client.HTTPConnection("172.29.141.5", 8080, timeout=9)
        headers = {"Content-Type": "application/json", "Cookie": self.cookie}
        body = json.dumps(data).encode() if data is not None else None
        try:
            connection.request(method, "/api/"+path, body=body, headers=headers)
            response = connection.getresponse()
            raw = response.read()
            if response.status != expected:
                raise RuntimeError(f"{method} {path}: HTTP {response.status}, expected {expected}")
            if response.getheader("Set-Cookie"):
                self.cookie = response.getheader("Set-Cookie").split(";")[0]
            self.backend = response.getheader("X-Backend")
            self.cache = response.getheader("X-Cache")
            self.version = response.getheader("X-Quiz-Version")
            if response.getheader("Content-Type","").startswith("application/json"):
                return json.loads(raw)
            return raw
        finally:
            connection.close()

    def login(self, name):
        accounts = dict(line.split("=", 1) for line in (state/"exam.env").read_text().splitlines())
        password = accounts["QUIZ_"+name.upper()+"_PASSWORD"]
        return self.call("login", "POST", {"login":name,"password":password})


def load(count, single=None):
    def one(_):
        start = time.monotonic()
        client = Client()
        try:
            assert client.call("hello") == b"hello-world"
            return client.backend, (time.monotonic()-start)*1000
        except (OSError, RuntimeError, http.client.HTTPException):
            return "error", (time.monotonic()-start)*1000

    started = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        results = list(pool.map(one, range(count)))
    elapsed = time.monotonic()-started
    distribution = Counter(name for name, _ in results)
    p95 = statistics.quantiles([ms for _, ms in results], n=100, method="inclusive")[94]
    print(f"HAProxy: {dict(distribution)}, errors={distribution['error']}, {count/elapsed:.1f} req/s, p95={p95:.2f} ms")
    expected = {single} if single else {"api-a", "api-b"}
    assert set(distribution) == expected, distribution


def roles():
    student, teacher, admin = Client(), Client(), Client()
    student.call("questions", expected=401)
    for client, role in [(student,"student"), (teacher,"teacher"), (admin,"admin")]:
        assert client.login(role)["role"] == role
    student.call("questions", expected=403)
    student.call("users", expected=403)
    teacher.call("users", expected=403)
    student.call("questions/2147483647","DELETE",expected=403)
    users = admin.call("users")
    assert len(users)>=3
    print("RBAC: anonymous 401, student editor 403, teacher admin 403, admin users 200")
    # Delete only the newly created fixture. Roles must change in an active session.
    username = "check_" + uuid.uuid4().hex
    credentials = {"login":username,"password":uuid.uuid4().hex}
    admin.call("users","POST",{**credentials,"role":"student"},201)
    try:
        user = next(x for x in admin.call("users") if x["login"] == username)
        test = Client()
        test.call("login","POST",credentials)
        test.call("questions", expected=403)
        admin.call("users/"+str(user["id"]), "PUT", {"role":"teacher"},204)
        test.call("questions")
        assert test.call("me")["role"] == "teacher"
        print("Account: created 201, student 403, role change 204, teacher 200")
    finally:
        for host in ("postgres","postgres-standby"):
            cmd = ["scripts/compose","exec","-T",host,"psql","-XAt","-U","postgres","-d","mini_test","-v","ON_ERROR_STOP=1"]
            if subprocess.run(cmd+["-c","SELECT pg_is_in_recovery()"],capture_output=True).stdout.strip() == b"f":
                subprocess.run(cmd+["-v","fixture="+username],input=b"DELETE FROM accounts WHERE login=:'fixture';",check=True,stdout=subprocess.DEVNULL)
                break
        else:
            raise RuntimeError("Cannot remove "+username)
    prompt = "Проверка двух подов " + uuid.uuid4().hex[:8]
    question = {"prompt":prompt,"correct_option":1,"options":["А","Б","В"]}
    created = teacher.call("questions","POST",question,201)
    try:
        quiz = student.call("quiz")
        assert any(q["prompt"] == prompt for q in quiz)
        assert not any("correct_option" in q for q in quiz)
        first = (student.backend,student.cache)
        assert student.call("quiz") == quiz
        assert first[1] == "MISS" and student.cache == "HIT"
        print(f"Redis: {first}, {(student.backend,student.cache)}")
        question["prompt"] += " (редакция)"
        teacher.call("questions/"+str(created["id"]),"PUT",question)
        assert any(q["prompt"] == question["prompt"] for q in student.call("quiz"))
    finally:
        teacher.call("questions/"+str(created["id"]),"DELETE",expected=204)
    quiz = student.call("quiz")
    attempt = {"id":str(uuid.uuid4()), "version":student.version, "answers":{str(q["id"]):1 for q in quiz}}
    student.call("attempts","POST",attempt,202)
    path = "attempts/"+attempt["id"]
    for _ in range(40):
        result = student.call(path)
        if result["status"]=="completed":
            break
        time.sleep(.25)
    assert result["status"]=="completed"
    teacher.call(path,expected=404)
    assert admin.call(path)==result
    print(f"JetStream: completed {result['score']}/{result['total']}, other user's read 404")
    for client in (student,teacher,admin):
        client.call("logout","POST",{},204)
        client.call("me",expected=401)


def waf():
    edge = Client(edge=True)
    assert edge.call("hello") == b"hello-world"
    for label, sample in [("SQLi","1 OR 1=1"), ("XSS","<script>alert(1)</script>")]:
        edge.call("hello?check="+quote(sample,safe=""),expected=403)
        print(f"ModSecurity {label}: 403")
    for i in range(1,11):
        try:
            edge.call("hello")
        except RuntimeError as error:
            if "HTTP 429" not in str(error):
                raise
            assert i == 10, "Wait 60 seconds with no other HTTPS requests and retry"
            print(f"Лимит: HTTP 429 после {i} разрешённых запросов, включая контрольный")
            return
    raise AssertionError("Лимит не сработал")


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("check",choices=["load","roles","waf"])
    parser.add_argument("--single", choices=["api-a","api-b"])
    parser.add_argument("--count",type=int,default=200)
    args=parser.parse_args()
    if args.check=="load":
        load(args.count, args.single)
    elif args.check=="roles":
        roles()
    else:
        waf()
