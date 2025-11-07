from flask import Flask, render_template, request
from dotenv import load_dotenv
load_dotenv()

import vertexai
import os

PROJECT_ID=os.getenv("PROJECT_ID")
LOCATION=os.getenv("REGION")
ENGINE=os.getenv("ENGINE_ID")

client = vertexai.Client(
    project=PROJECT_ID,
    location=LOCATION,)

agent = client.agent_engines.get(
    name=f"projects/{PROJECT_ID}/locations/{LOCATION}/reasoningEngines/{ENGINE}")

app = Flask(__name__)

def _get_or_create_session_id(user_id):
    response = agent.list_sessions(user_id=user_id)
    if not response or "sessions" not in response or len(response["sessions"]) == 0:
        session = agent.create_session(user_id=user_id)
    else:
        session = response["sessions"][-1]
    return session 

@app.route('/')
def index():
    return render_template('index.html')

@app.route('/history')
def history():
    user_id = "guest"
    session = _get_or_create_session_id(user_id)
    session_name = f"{agent.api_resource.name}/sessions/{session["id"]}"
    events = []
    for event in client.agent_engines.sessions.events.list(
        name = session_name,
    ):
        events.append(event.to_json_dict())
    return events, 200

@app.route('/query', methods=['POST'])
async def query_adk_agent():
    user_id = "guest"
    session = _get_or_create_session_id(user_id)
    events = []
    for event in agent.stream_query(
        user_id=user_id,
        session_id=session["id"],
        message=request.json.get("message"),
    ):
        events.append(event)
    
    return events, 200

if __name__ == '__main__':
    app.run(debug=True)
