"""Perch 안에서 도는 대화가 끝나면 Perch를 종료하고 dist/Perch.app을 다시 연다.

Perch를 바로 끄면 이 스크립트를 부른 대화도 끊기므로, 답변이 끝나기를 따로 기다린다.
기록: ~/Library/Logs/perch-restart.log
"""
import glob, json, os, subprocess, sys, time

APP = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "dist", "Perch.app")


def ps(pid, field):
    return subprocess.run(["ps", "-o", field + "=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()


def is_perch(pid):
    return ps(pid, "command").startswith(APP + "/Contents/MacOS/Perch")


def log(*parts):
    print(time.strftime("%H:%M:%S"), *parts, flush=True)


def wait(perch, status_file):
    calm, end = 0, time.time() + 3600
    while calm < 3:
        if time.time() > end:
            return log("답변이 끝나지 않아 그만둠")
        time.sleep(1)
        try:
            with open(status_file) as f:
                status = json.load(f).get("status")
        except FileNotFoundError:
            status = "idle"
        except ValueError:
            status = "busy"
        calm = calm + 1 if status in ("idle", "shell") else 0
    if not is_perch(perch):
        return log("Perch가 이미 꺼져 있음")
    script = f"ObjC.import('AppKit'); $.NSRunningApplication.runningApplicationWithProcessIdentifier({perch}).terminate"
    subprocess.run(["osascript", "-l", "JavaScript", "-e", script])
    for _ in range(120):
        if not is_perch(perch):
            time.sleep(1)
            return log("다시 열기", subprocess.run(["open", APP]).returncode)
        time.sleep(1)
    log("종료되지 않아 그만둠")


if len(sys.argv) == 3:
    wait(int(sys.argv[1]), sys.argv[2])
    sys.exit()

pid, child = os.getpid(), None
while pid > 1 and not is_perch(pid):
    child, pid = pid, int(ps(pid, "ppid") or 0)
files = glob.glob(os.path.expanduser(f"~/.claude*/sessions/{child}.json"))
if pid <= 1 or not files:
    sys.exit("Perch 안에서 도는 대화가 아닙니다.")
with open(os.path.expanduser("~/Library/Logs/perch-restart.log"), "w") as out:
    waiter = subprocess.Popen([sys.executable, os.path.abspath(__file__), str(pid), files[0]],
                              start_new_session=True, stdin=subprocess.DEVNULL, stdout=out, stderr=out, cwd="/")
print("답변이 끝나면 다시 켭니다. pid", waiter.pid)
