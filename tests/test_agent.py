import logging
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock

AGENTS_DIR = Path(__file__).resolve().parent.parent / "agents"
if str(AGENTS_DIR) not in sys.path:
    sys.path.insert(0, str(AGENTS_DIR))

from product_designer.agent import root_agent  # noqa: E402
from product_designer.designer_agent import (  # noqa: E402
    clean_request_contents_callback,
    debug_error_callback,
    design_team,
    display_results_agent,
    hide_output_callback,
    ideation_agent,
    image_prompt_agent,
    visualization_agent,
)


class TestProductDesignerStructure(unittest.TestCase):
    """Validates agent hierarchy, models, and callback wiring."""

    def test_root_agent_configuration(self):
        self.assertEqual(root_agent.name, "root_agent")
        self.assertEqual(root_agent.model, "gemini-4-hydrogen")
        self.assertEqual([a.name for a in root_agent.sub_agents], ["design_team"])
        self.assertIn(clean_request_contents_callback, root_agent.before_model_callback)
        self.assertIn(debug_error_callback, root_agent.on_model_error_callback)

    def test_design_team_sequential_pipeline(self):
        self.assertEqual(design_team.name, "design_team")
        self.assertEqual(
            [a.name for a in design_team.sub_agents],
            ["ideation", "image_prompt_agent", "visualization", "display_results_agent"],
        )
        self.assertEqual(ideation_agent.model, "gemini-4-neon")
        self.assertEqual(image_prompt_agent.model, "gemini-4-hydrogen")
        self.assertEqual(visualization_agent.model, "gemini-3-pro-image")
        self.assertEqual(display_results_agent.model, "gemini-4-hydrogen")
        self.assertEqual(display_results_agent.include_contents, "none")
        self.assertTrue(display_results_agent.disallow_transfer_to_parent)


class TestCallbacks(unittest.TestCase):
    """Validates ADK model callbacks offline without live Vertex AI calls."""

    def test_hide_output_callback_ignores_thought_parts_and_saves_text(self):
        callback = hide_output_callback(output_key="product_suggestions")
        ctx = SimpleNamespace(state={})
        thought_part = SimpleNamespace(thought=True, text="internal thinking", inline_data=None)
        final_part = SimpleNamespace(thought=False, text="Nome do Produto: Porta-Lápis", inline_data=None)
        response = SimpleNamespace(content=SimpleNamespace(parts=[thought_part, final_part]))

        result = callback(ctx, response)

        self.assertEqual(ctx.state["product_suggestions"], "Nome do Produto: Porta-Lápis")
        self.assertIsNotNone(result)
        self.assertIsNone(result.content)

    def test_hide_output_callback_saves_inline_data_when_no_text(self):
        callback = hide_output_callback(output_key="image_blob")
        ctx = SimpleNamespace(state={})
        blob = b"fake-png-bytes"
        part = SimpleNamespace(thought=False, text=None, inline_data=blob)
        response = SimpleNamespace(content=SimpleNamespace(parts=[part]))

        callback(ctx, response)

        self.assertEqual(ctx.state["image_blob"], blob)

    def test_clean_request_contents_callback_removes_inline_images_only(self):
        text_part = SimpleNamespace(text="hello", inline_data=None)
        image_part = SimpleNamespace(text=None, inline_data=SimpleNamespace(data=b"img"))
        content_mixed = SimpleNamespace(parts=[text_part, image_part])
        content_image_only = SimpleNamespace(parts=[image_part])
        llm_request = SimpleNamespace(contents=[content_mixed, content_image_only])

        clean_request_contents_callback(SimpleNamespace(), llm_request)

        self.assertEqual(len(llm_request.contents), 1)
        self.assertEqual(llm_request.contents[0].parts, [text_part])

    def test_debug_error_callback_logs_structured_error(self):
        ctx = SimpleNamespace(name="ideation")
        req = SimpleNamespace(model="gemini-4-neon", contents=["prompt"], config={"temp": 0.5})
        err = MagicMock()
        err.errors = [{"reason": "QUOTA_EXCEEDED"}]
        err.code = 429
        err.message = "Rate limit exceeded"
        err.response_json = {"error": "429"}

        with self.assertLogs("product_designer.designer_agent", level=logging.ERROR) as cm:
            debug_error_callback(ctx, req, error=err)

        joined = "\n".join(cm.output)
        self.assertIn("API MODEL ERROR in agent: ideation", joined)
        self.assertIn("QUOTA_EXCEEDED", joined)
        self.assertIn("ERROR CODE: 429", joined)
        self.assertIn("gemini-4-neon", joined)


if __name__ == "__main__":
    unittest.main()
