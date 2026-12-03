import importlib.util
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

APP_PATH = Path(__file__).resolve().parent.parent / "cmd" / "app" / "app.py"


def load_flask_app(mock_agent):
    """Load cmd/app/app.py with a mocked vertexai client."""
    mock_client = MagicMock()
    mock_client.agent_engines.get.return_value = mock_agent
    mock_client.agent_engines.list_session_events.return_value = []

    fake_vertexai = types.ModuleType("vertexai")
    fake_vertexai.Client = MagicMock(return_value=mock_client)

    fake_dotenv = types.ModuleType("dotenv")
    fake_dotenv.load_dotenv = lambda *args, **kwargs: None

    env = {
        "PROJECT_ID": "bill-arki1-26-12",
        "REGION": "us-central1",
        "ENGINE_ID": "1234567890",
    }
    app_dir = str(APP_PATH.parent)
    spec = importlib.util.spec_from_file_location("app", APP_PATH)
    module = importlib.util.module_from_spec(spec)
    module.__file__ = str(APP_PATH)

    added_path = app_dir not in sys.path
    if added_path:
        sys.path.insert(0, app_dir)
    try:
        with patch.dict(sys.modules, {"vertexai": fake_vertexai, "dotenv": fake_dotenv, "app": module}), patch.dict(
            "os.environ", env, clear=False
        ):
            spec.loader.exec_module(module)
    finally:
        if added_path and app_dir in sys.path:
            sys.path.remove(app_dir)

    return module, mock_client


class TestFrontendApp(unittest.TestCase):
    """Tests Flask demo routes with mocked Vertex AI Agent Engine."""

    def test_index_renders_product_design_assistant(self):
        mock_agent = MagicMock()
        module, _ = load_flask_app(mock_agent)
        client = module.app.test_client()

        resp = client.get("/")

        self.assertEqual(resp.status_code, 200)
        self.assertIn(b"Product Design Assistant", resp.data)

    def test_history_creates_session_when_empty_and_returns_events(self):
        mock_agent = MagicMock()
        mock_agent.api_resource.name = "projects/bill-arki1-26-12/locations/us-central1/reasoningEngines/123"
        mock_agent.list_sessions.return_value = {"sessions": []}
        mock_agent.create_session.return_value = {"id": "sess-001"}

        fake_event = MagicMock()
        fake_event.to_json_dict.return_value = {"author": "root_agent", "content": {"parts": [{"text": "Oi"}]}}

        module, mock_client = load_flask_app(mock_agent)
        mock_client.agent_engines.list_session_events.return_value = [fake_event]
        client = module.app.test_client()

        resp = client.get("/history")

        self.assertEqual(resp.status_code, 200)
        mock_agent.create_session.assert_called_once_with(user_id="guest")
        self.assertEqual(resp.get_json(), [{"author": "root_agent", "content": {"parts": [{"text": "Oi"}]}}])

    def test_query_reuses_latest_session_and_streams_response(self):
        mock_agent = MagicMock()
        mock_agent.list_sessions.return_value = {"sessions": [{"id": "sess-old"}, {"id": "sess-latest"}]}
        mock_agent.stream_query.return_value = [{"content": {"parts": [{"text": "Sugestão pronta"}]}}]

        module, _ = load_flask_app(mock_agent)
        client = module.app.test_client()

        resp = client.post("/query", json={"message": "Quero um porta-lápis"})

        self.assertEqual(resp.status_code, 200)
        mock_agent.stream_query.assert_called_once_with(
            user_id="guest",
            session_id="sess-latest",
            message="Quero um porta-lápis",
        )
        self.assertEqual(resp.get_json(), [{"content": {"parts": [{"text": "Sugestão pronta"}]}}])


if __name__ == "__main__":
    unittest.main()
