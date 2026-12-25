"""A stand-in for OpenRouter's chat-completions endpoint, for the screen-off check.

    python tool/fake_openrouter.py <port> <log-file> [score]

Answers every request with the same three marks (default 40, so no sentence is
passed and the loop keeps going) and appends one line per request to the log:
the bearer token's presence, the model and the size of the audio it received.
"""
import base64
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port, log_path = int(sys.argv[1]), sys.argv[2]
score = int(sys.argv[3]) if len(sys.argv) > 3 else 40


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        audio = body["messages"][0]["content"][1]["input_audio"]
        with open(log_path, "a") as log:
            log.write(
                f"{self.path} auth={'yes' if self.headers.get('Authorization') else 'no'} "
                f"model={body['model']} format={audio['format']} "
                f"audio_bytes={len(base64.b64decode(audio['data']))}\n"
            )
        marks = {"vocabulary": score, "pronunciation": score, "fluency": score}
        reply = json.dumps({"choices": [{"message": {"content": json.dumps(marks)}}]})
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(reply.encode())

    def log_message(self, *args):
        pass


HTTPServer(("127.0.0.1", port), Handler).serve_forever()
