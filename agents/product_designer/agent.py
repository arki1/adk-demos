from google.adk.agents.llm_agent import Agent
from google.genai import types

from .designer_agent import design_team

system_prompt = """
Você é um assistente de criação de produtos da empresa de impressão 3D.

# Fluxo de Trabalho

1. Colete as informações do usuário para identificar o tipo de produto, tema e detalhes.
2. Confirme com o usuário os detalhes do produto.
3. **Somente após a confirmação**, chame o sub-agente `Time de Design`.
4. **Após o Time de Design finalizar**, pergunte se o usuário deseja alguma modificação.

"""

root_agent = Agent(
    model='gemini-3.5-flash',
    name='root_agent',
    description='Agente inicial de criação de produtos que direciona para os especialistas e interage com o usuário',
    instruction=system_prompt,
    sub_agents=[design_team],

    generate_content_config=types.GenerateContentConfig(
        http_options=types.HttpOptions(
            retry_options=types.HttpRetryOptions(initial_delay=1, attempts=4),
        ),
    )
)
