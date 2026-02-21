from flask import Flask, jsonify
import os, socket, datetime

app = Flask(__name__)

@app.route("/")
def index():
    return jsonify({
        "service": "service-b",
        "host": socket.gethostname(),
        "status": "running",
        "version": "1.0",
        "timestamp": datetime.datetime.utcnow().isoformat() + "Z"
    })

@app.route("/health")
def health():
    return jsonify({"status": "healthy", "service": "service-b"}), 200

@app.route("/info")
def info():
    return jsonify({
        "service": "service-b",
        "version": "1.0",
        "host": socket.gethostname(),
        "env": os.environ.get("APP_ENV", "production"),
        "port": os.environ.get("PORT", "5001")
    })

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 5001)))
