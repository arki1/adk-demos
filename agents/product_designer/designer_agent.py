from google.adk.agents.llm_agent import Agent
from google.adk.agents.sequential_agent import SequentialAgent
from google.adk.agents.callback_context import CallbackContext
from google.adk.models import LlmResponse
from google.genai import types
from typing import Optional

def hide_output_callback(output_key="output"):
    """ Exemplo de callback que oculta o output do LLM e o salva no contexto do agente. """

    def _callback_impl(callback_context: CallbackContext, llm_response: LlmResponse):
        agent = callback_context
        output = llm_response.content.parts[0].text
        callback_context.session.state[output_key] = output
        return LlmResponse()

    return _callback_impl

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
    )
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
    disallow_transfer_to_parent=True,
)

design_team = SequentialAgent(
    name = "design_team",
    description = "Agente sequencial que irá propor uma ideia de produto.",
    sub_agents = [ideation_agent, image_prompt_agent, visualization_agent, display_results_agent],
)
