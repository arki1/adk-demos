import logging
from google.adk.agents.llm_agent import Agent
from google.adk.agents.sequential_agent import SequentialAgent
from google.adk.agents.callback_context import CallbackContext
from google.adk.models import LlmResponse
from google.genai import types
from typing import Optional

logger = logging.getLogger(__name__)

def hide_output_callback(output_key="output"):
    """ Exemplo de callback que oculta o output do LLM e o salva no contexto do agente. """

    def _callback_impl(callback_context: CallbackContext, llm_response: LlmResponse):
        agent = callback_context
        if llm_response.content and llm_response.content.parts:
            part = llm_response.content.parts[0]
            if hasattr(part, 'thought_signature'):
                part.thought_signature = None
            if getattr(part, 'text', None):
                output = part.text
            elif getattr(part, 'inline_data', None):
                output = part.inline_data
            else:
                output = part
            callback_context.session.state[output_key] = output
        return LlmResponse()

    return _callback_impl

def clean_response_callback(callback_context: CallbackContext, llm_response: LlmResponse):
    """ Callback para remover thought_signature da resposta do modelo assim que gerada. """
    if llm_response and llm_response.content and llm_response.content.parts:
        for part in llm_response.content.parts:
            if hasattr(part, 'thought_signature'):
                part.thought_signature = None
    return llm_response

def clean_request_contents_callback(callback_context, llm_request):
    """ Callback para limpar thought_signature e partes de imagem do payload do modelo. """
    if llm_request.contents:
        cleaned_contents = []
        for content in llm_request.contents:
            if hasattr(content, 'parts') and content.parts:
                new_parts = []
                for part in content.parts:
                    if hasattr(part, 'thought_signature'):
                        part.thought_signature = None
                    if not getattr(part, 'inline_data', None):
                        new_parts.append(part)
                if new_parts:
                    content.parts = new_parts
                    cleaned_contents.append(content)
        llm_request.contents = cleaned_contents

def debug_error_callback(callback_context, llm_request, **kwargs):
    exception = kwargs.get('error')
    log_lines = ["=" * 80, f"API MODEL ERROR in agent: {getattr(callback_context, 'name', 'unknown')}"]

    errors = getattr(exception, 'errors', None)
    if errors:
        for error in errors:
            log_lines.append(f"Reason: {error.get('reason') if isinstance(error, dict) else error}")
            log_lines.append(f"Parameter/Metadata Details: {error}")

    log_lines.append(f"ERROR: {repr(exception)}")
    if hasattr(exception, 'code'):
        log_lines.append(f"ERROR CODE: {exception.code}")
    if hasattr(exception, 'message'):
        log_lines.append(f"ERROR MESSAGE: {exception.message}")
    if hasattr(exception, 'response_json'):
        log_lines.append(f"RESPONSE JSON: {exception.response_json}")

    log_lines.append(f"REQUEST MODEL: {getattr(llm_request, 'model', None)}")
    log_lines.append(f"REQUEST CONTENTS: {getattr(llm_request, 'contents', None)}")
    log_lines.append(f"REQUEST CONFIG: {getattr(llm_request, 'config', None)}")
    log_lines.append("=" * 80)

    logger.error("\n".join(log_lines))

ideation_agent = Agent(
    name = "ideation",
    description = "Especialista em criação de idéias de produtos.",
    instruction = """
        Você é um especialista em criação de idéias de produtos para impressão 3D.       

        Os produtos propostos devem ser fáceis de modelar em programas como ThinkerCad ou Blender.

        Os produtos devem ser planejados para impressão colorida com impressora de filamento,
        e ter o mínimo de pós-processamento.

        A saída deve seguir o formato abaixo:

        Nome do Produto:
        - Descrição:
        - Customização:
        - Dicas para a Impressão:

        Não inclua qualquer texto adicional como boas vindas, agradecimentos.
        Seja objetivo na resposta.

        Crie um único produto final.
    """,
    model = "gemini-3.1-pro-preview",
    generate_content_config=types.GenerateContentConfig(
        http_options=types.HttpOptions(
            retry_options=types.HttpRetryOptions(initial_delay=1, attempts=4),
        ),
    ),
    after_model_callback=[hide_output_callback(output_key="product_suggestions")],
    on_model_error_callback=[debug_error_callback],
)

image_prompt_agent = Agent(
    name = "image_prompt_agent",
    description = "Especialista em criar prompt para imagem de produto.",
    instruction = """
        Crie um prompt para criar uma imagem de produto com a descrição abaixo.
        Otimize o prompt para servir como guia para o gemini-2.5-flash-image.
        A proposta é que o produto seja o destaque, e que ele esteja sobre um ambiente
        de estúdio fotográfico, sem nada ao fundo.

        Deixe o prompt em português e não em inglês.

        A sua resposta deve ter somente o prompt e mais nada.

        Produto: {product_suggestions?}
    """,
    model = "gemini-3.5-flash",
    generate_content_config=types.GenerateContentConfig(
        http_options=types.HttpOptions(
            retry_options=types.HttpRetryOptions(initial_delay=1, attempts=4),
        ),
    ),
    after_model_callback=[hide_output_callback(output_key="product_prompt")],
    on_model_error_callback=[debug_error_callback],
)

visualization_agent = Agent(
    name = "visualization",
    description = "Especialista em criar imagens das idéias de produto.",
    instruction = """
        Crie uma imagem: {product_prompt?}
    """,

    model = "gemini-3.1-flash-image",
    generate_content_config=types.GenerateContentConfig(
        temperature=0.5,
        max_output_tokens=32768,
        response_modalities=["IMAGE"],
        image_config=types.ImageConfig(
            aspect_ratio="1:1",
            image_size="512",
        ),
        http_options=types.HttpOptions(
            retry_options=types.HttpRetryOptions(initial_delay=1, attempts=4),
        ),
    ),
    after_model_callback=[clean_response_callback],
    on_model_error_callback=[debug_error_callback],
)

display_results_agent = Agent(
    name = "display_results_agent",
    description = "Exibe o descritivo do produto formatado em Markdown.",
    instruction = """
        Formate os detalhes do produto utilizando as diretivas abaixo para produzir
        uma saida em Markdown:

        - Escreva o prompt usado para criar a imagem entre aspas: "{product_prompt?}".
        - Adicione uma linha horizontal, em uma nova linha, com formato markdown: -----
        - Apresente o texto descritivo e dicas de produção, com uma quebra de linha ao final: {product_suggestions?}
        - Ao final, em um novo parágrafo, pergunte ao usuário se ele gostaria de modificações.
        - Retorne o controle para o root_agent.
    """,
    model = "gemini-3.5-flash",
    generate_content_config=types.GenerateContentConfig(
        http_options=types.HttpOptions(
            retry_options=types.HttpRetryOptions(initial_delay=1, attempts=4),
        ),
    ),
    include_contents="none",
    before_model_callback=[clean_request_contents_callback],
    after_model_callback=[clean_response_callback],
    on_model_error_callback=[debug_error_callback],
    disallow_transfer_to_parent=True,
)

design_team = SequentialAgent(
    name = "design_team",
    description = "Agente sequencial que irá propor uma ideia de produto.",
    sub_agents = [ideation_agent, image_prompt_agent, visualization_agent, display_results_agent],
)
