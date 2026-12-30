#!/usr/bin/env python3
"""本机测试用 WebDAV 服务，只监听 127.0.0.1，匿名访问，无第三方依赖。

用法：python3 scripts/test-webdav.py [端口] [目录]
默认：端口 8090，目录 ~/DavDropTest（不存在时创建并放入示例文件）
"""
import mimetypes
import os
import shutil
import sys
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote, unquote, urlparse
from xml.sax.saxutils import escape

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8090
ROOT = os.path.realpath(os.path.expanduser(sys.argv[2] if len(sys.argv) > 2 else "~/DavDropTest"))

SAMPLES = {
    "website/index.html": "<!doctype html><title>DavDrop</title><h1>DavDrop 测试站点</h1>\n",
    "website/robots.txt": "User-agent: *\nDisallow:\n",
    "website/assets/index.js": "console.log('DavDrop');\n" * 200,
    "website/assets/index.css": "body { margin: 0; }\n" * 80,
    "docs/使用说明.md": "# 测试目录\n\n这里的文件可以随意上传、改名、移动和删除。\n",
    "空文件夹/": "",
}


def create_samples():
    for relative, text in SAMPLES.items():
        path = os.path.join(ROOT, relative)
        if relative.endswith("/"):
            os.makedirs(path)
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as file:
            file.write(text)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def local_path(self, url):
        path = os.path.realpath(os.path.join(ROOT, unquote(urlparse(url).path).lstrip("/")))
        if path != ROOT and not path.startswith(ROOT + os.sep):
            raise PermissionError(url)
        return path

    def handle_one_request(self):
        try:
            super().handle_one_request()
        except PermissionError:
            self.reply(403)
        except (ConnectionResetError, BrokenPipeError):
            self.close_connection = True

    def reply(self, status, body=b"", content_type="text/plain; charset=utf-8"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def read_body(self, file=None):
        remaining = int(self.headers.get("Content-Length") or 0)
        while remaining > 0:
            chunk = self.rfile.read(min(65536, remaining))
            if not chunk:
                break
            if file:
                file.write(chunk)
            remaining -= len(chunk)

    def do_OPTIONS(self):
        self.read_body()
        self.reply(200)

    def do_HEAD(self):
        self.reply(200 if os.path.exists(self.local_path(self.path)) else 404)

    def do_GET(self):
        path = self.local_path(self.path)
        if not os.path.isfile(path):
            self.reply(404)
            return
        with open(path, "rb") as file:
            self.reply(200, file.read(), mimetypes.guess_type(path)[0] or "application/octet-stream")

    def do_PROPFIND(self):
        self.read_body()
        path = self.local_path(self.path)
        if not os.path.exists(path):
            self.reply(404)
            return
        entries = [path]
        if os.path.isdir(path) and self.headers.get("Depth") != "0":
            entries += [os.path.join(path, name) for name in sorted(os.listdir(path))]
        body = "".join(self.describe(entry) for entry in entries)
        xml = f'<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">{body}</D:multistatus>'
        self.reply(207, xml.encode(), "application/xml; charset=utf-8")

    def describe(self, path):
        is_dir = os.path.isdir(path)
        relative = "" if path == ROOT else os.path.relpath(path, ROOT)
        href = "/" + quote(relative) + ("/" if is_dir and relative else "")
        info = os.stat(path)
        if is_dir:
            kind = "<D:resourcetype><D:collection/></D:resourcetype>"
        else:
            mime = mimetypes.guess_type(path)[0] or "application/octet-stream"
            kind = (
                f"<D:resourcetype/><D:getcontentlength>{info.st_size}</D:getcontentlength>"
                f"<D:getcontenttype>{mime}</D:getcontenttype>"
            )
        return (
            f"<D:response><D:href>{href}</D:href><D:propstat><D:prop>"
            f"<D:displayname>{escape(os.path.basename(path))}</D:displayname>"
            f"<D:getlastmodified>{formatdate(info.st_mtime, usegmt=True)}</D:getlastmodified>{kind}"
            f"</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"
        )

    def do_MKCOL(self):
        self.read_body()
        path = self.local_path(self.path)
        if os.path.exists(path):
            self.reply(405)
        elif not os.path.isdir(os.path.dirname(path)):
            self.reply(409)
        else:
            os.mkdir(path)
            self.reply(201)

    def do_PUT(self):
        path = self.local_path(self.path)
        if not os.path.isdir(os.path.dirname(path)):
            self.read_body()
            self.reply(409)
            return
        with open(path, "wb") as file:
            self.read_body(file)
        self.reply(201)

    def do_DELETE(self):
        self.read_body()
        path = self.local_path(self.path)
        if path == ROOT:
            self.reply(403)
        elif not os.path.exists(path):
            self.reply(404)
        else:
            remove(path)
            self.reply(204)

    def do_MOVE(self):
        self.transfer(shutil.move)

    def do_COPY(self):
        self.transfer(lambda src, dst: shutil.copytree(src, dst) if os.path.isdir(src) else shutil.copy2(src, dst))

    def transfer(self, action):
        self.read_body()
        source = self.local_path(self.path)
        target = self.local_path(self.headers["Destination"])
        if not os.path.exists(source):
            self.reply(404)
            return
        # 源、目标相同或互相包含时直接拒绝，避免覆盖时把源一起删掉
        if ROOT in (source, target) or (source + os.sep).startswith(target + os.sep) or (target + os.sep).startswith(source + os.sep):
            self.reply(403)
            return
        replaced = os.path.exists(target)
        if replaced:
            if self.headers.get("Overwrite") == "F":
                self.reply(412)
                return
            remove(target)
        action(source, target)
        self.reply(204 if replaced else 201)


def remove(path):
    if os.path.isdir(path):
        shutil.rmtree(path)
    else:
        os.remove(path)


if __name__ == "__main__":
    if not os.path.exists(ROOT):
        create_samples()
    print(f"测试 WebDAV：http://127.0.0.1:{PORT}/\n文件目录：{ROOT}\n按 Ctrl+C 停止", flush=True)
    try:
        ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
    except KeyboardInterrupt:
        pass
