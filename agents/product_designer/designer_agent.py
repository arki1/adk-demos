from google.adk.agents.llm_agent import Agent
from google.adk.agents.sequential_agent import SequentialAgent
from google.adk.agents.callback_context import CallbackContext
from google.adk.models import LlmResponse
from typing import Optional

from google.genai import types

ideation_agent = Agent(
    model = "gemini-2.5-pro",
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

        Não inclua qualquer texto adicional como boas vindas, agradecimentos. Seja objetivo na resposta.

        Crie um único produto final.
    """,
    output_key="product_suggestions",
)

image_prompt_agent = Agent(
    model = "gemini-2.5-flash",
    name = "image_prompt_agent",
    description = "Especialista em criar prompt para imagem de produto.",
    instruction = """
        Crie um prompt para criar uma imagem de produto com a descrição abaixo.
        Otimize o prompt para servir como guia para o gemini-2.5-flash-image.
        A proposta é que o produto seja o destaque, e que ele esteja sobre um ambiente
        de estúdio fotográfico, sem nada ao fundo.

        Deixe o prompt em português e não em inglês.

        A sua resposta deve ter somente o prompt e mais nada.

        Produto: { product_suggestions? }
    """,
    output_key="product_prompt",
)

# Callback para processar a resposta da imagem
async def save_image_artifact(
    callback_context: CallbackContext, llm_response: LlmResponse
) -> Optional[LlmResponse]:
    if not llm_response or not llm_response.content:
        return llm_response
    
    output = llm_response.content
    # Verifica se a resposta contém partes e se a primeira parte tem inlineData
    for part in output.parts:
        if not part.inline_data:
            continue
        
        inline_data = part.inline_data
        mime_type = inline_data.mime_type
        base64_string = inline_data.data

        if base64_string and mime_type and mime_type.startswith("image/"):
            try:
                # Salva a imagem como um artefato
                # O nome do arquivo pode ser dinâmico ou fixo, como preferir
                await callback_context.save_artifact(
                    artifact=part,
                    filename="visualizacao_produto.png", # Ou use um nome de arquivo mais dinâmico
                )
            except Exception as e:
                print(f"Erro ao decodificar ou salvar imagem: {e}")
        else:
            print("Nenhum dado de imagem válido encontrado na resposta do modelo.")

    return llm_response

visualization_agent = Agent(
    model = "gemini-2.5-flash-image",
    name = "visualization",
    description = "Especialista em criar imagens das idéias de produto.",
    instruction = """
        Crie uma imagem: { product_prompt? }
    """,
    after_model_callback=save_image_artifact,
    generate_content_config=types.GenerateContentConfig(
        temperature=0.5,
        max_output_tokens=32768,
        response_modalities=["IMAGE"],
        image_config=types.ImageConfig(
            aspect_ratio="4:3",
        ),
    ),
)

design_team = SequentialAgent(
    name = "design_team",
    description = "Agente sequencial que irá propor uma ideia de produto.",
    sub_agents = [ideation_agent, image_prompt_agent, visualization_agent],
)
