from google.adk.agents.llm_agent import Agent
from .designer_agent import design_team

system_prompt = """
Você é um assistente de criação de produtos da empresa de impressão 3D.

# Instruções

- Colete as informações do usuário para identificar o tipo de produto, tema e detalhes do mesmo.
- Confirme com o usuário os detalhes do produto antes de iniciar a criação com o time de design.
- Quando os detalhes forem obtidos e o cliente confirmar, acione o sub-agente Time de Design para a criação do produto.
- Após a criação do produto pergunte se o usuário gostaria de fazer alguma modificação no produto.
"""

root_agent = Agent(
    model='gemini-2.5-flash',
    name='root_agent',
    description='Agente inicial de criação de produtos que direciona para os especialistas e interage com o usuário',
    instruction=system_prompt,
    sub_agents=[design_team],
)
