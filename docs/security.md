# Segurança

## Identidade e permissões

- O job plan assume uma role AWS somente de leitura por OIDC; o job apply/destroy assume uma role distinta depois da aprovação do GitHub Environment. A trust policy limita repositório, branch e Environment. Nenhuma access key AWS fica em GitHub Secrets.
- Uma role específica pode somente atualizar o endpoint do cluster EKS configurado, para liberar temporariamente o IP `/32` do runner. Há outras roles separadas para push de imagem, EKS/node group, controller e service accounts de workloads.
- Para o provider Helm conseguir ler o estado das releases, a role de plan tem leitura Kubernetes e leitura de Secrets somente em `kube-system`, `argocd` e `monitoring`. Ela não pode alterar recursos AWS nem Kubernetes; o acesso a esses Secrets é uma concessão de confidencialidade necessária ao plan dos charts.
- Worker nodes são privados e não aceitam SSH público.
- A role apply/destroy já permite `ec2:Describe*` e `kms:DescribeKey`, usados pela verificação pós-destroy após a descoberta de candidatos via `tag:GetResources`. A condição de tags de `kms:DescribeKey` limita a consulta à chave gerenciada pelo projeto; a chave persistente do state não recebe essas tags e fica fora dos candidatos.
- EKS Pod Identity associa uma role a cada service account relevante. O agente é pré-requisito e será instalado como EKS add-on. [Guia AWS de Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identity-association.html).
- A role da aplicação pode ler apenas o ARN/path do token necessário. Descriptografia KMS será limitada ao recurso/chave aplicável; escrita fica reservada a uma identidade de renovação futura.
- As roles de infraestrutura recebem acesso ao parâmetro configurado por caminho exato: plan somente `ssm:GetParameter`, apply/destroy `ssm:GetParameter` e `ssm:PutParameter`. A role de plan não recebe `kms:Decrypt` para o token.

## Segredos

O bucket persistente do Terraform state usa SSE-KMS com uma chave customer-managed de rotação automática. A chave e o bucket têm política `Retain` para impedir perda acidental do state; as roles plan e apply têm apenas as permissões KMS necessárias ao backend.

Token da API Intelbras é armazenado em Parameter Store `SecureString`, por exemplo `/intelbras/lab/api/token`. Após aplicar a plataforma, a pipeline cria o parâmetro com um valor marcador somente se ele ainda não existir; execuções seguintes preservam seu conteúdo. Preencha o valor do parâmetro depois, por um canal seguro, sobrescrevendo o marcador. O token não passa por Terraform nem pelos logs, outputs, planos ou state. Até inserir o token, a aplicação não conseguirá autenticar. O SDK usa credenciais temporárias do Pod Identity.

O Argo CD não recebe credenciais de repositório privado versionadas. Quando o repositório da aplicação for privado, a credencial deve ser provisionada por segredo protegido fora do Git e limitada ao repositório de leitura.

## Rede e tráfego

- Subnets privadas hospedam workers e pods sem IP público; NAT oferece saída, incluindo chamadas da aplicação às APIs Intelbras, sempre por HTTPS.
- A API do EKS tem endpoint privado habilitado. O workflow habilita acesso público temporário somente para o `/32` do runner GitHub-hosted ativo e desabilita esse acesso no cleanup. O acesso Kubernetes também exige IAM e RBAC.
- A role `intelbras-case-lab-eks-viewer` permite que a sessão root assuma credenciais STS temporárias e consulte workloads pela access entry `AmazonEKSViewPolicy`. A access entry aponta para a role; não são criadas access keys nem concedida administração do cluster.
- O cleanup `if: always()` cobre falhas normais de etapa, mas cancelamento forçado ou perda do runner pode impedir a limpeza; nesse caso, o endpoint pode permanecer público restrito ao último `/32`. Verifique e feche o acesso no próximo workflow. O plano de produção deve usar endpoint privado e runner dentro da VPC.
- O ALB atende HTTP somente para demonstração e tráfego sem informação sensível. A rota pública `/argocd` expõe uma interface administrativa; HTTP não criptografa credenciais nem cookies em trânsito. Acesse somente por uma rede confiável, mantenha autenticação habilitada e troque a senha inicial. Produção requer HTTPS no ALB, certificado e gestão de domínio/certificado.
- O SG dos nodes permite HTTPS de saída para endpoints EKS/ECR e APIs externas via NAT, além de tráfego entre nodes limitado ao próprio SG. Não mantém saída irrestrita em todas as portas.
- O módulo EKS upstream declara uma regra padrão de egress aberto. O projeto sobrescreve a chave `egress_all` para TCP 443 e mantém a regra entre nodes limitada ao próprio SG. Como o Trivy analisa também o código genérico do módulo e não consegue inferir essa sobrescrita, `.trivyignore.yaml` registra uma exceção apenas para `AWS-0104` no arquivo `terraform-aws-modules/eks/aws/node_groups.tf`; o mesmo achado em qualquer outro caminho continua bloqueando a validação. A exceção deve ser reavaliada ao atualizar o módulo EKS.
- Security Groups devem aceitar somente tráfego necessário entre ALB, nodes e endpoint do cluster.
- WAF usa regras AWS Managed Rules e rate-based rule configurável. Começar em modo que permita observar falsos positivos antes de regras mais restritivas.
- A flag `destroy` não desliga recursos por `count`; muda apenas o fluxo de pipeline.

## CI e revisão

Pushes para qualquer branch e Pull Requests executam validação YAML, Gitleaks CLI, terraform fmt/validate, TFLint e scanner IaC sem credenciais AWS e sem Apply. Após um push validado em branch diferente de `main`, a pipeline abre um PR para `main` se ainda não houver um PR aberto daquela branch. Novos pushes atualizam o PR existente; após um PR ser mergeado, um push posterior nessa branch pode abrir outro PR. O scanner usa a imagem oficial do Gitleaks fixada por digest e percorre o histórico Git completo, sem depender da licença do wrapper `gitleaks-action`. Configurar branch protection, revisão obrigatória e secret scanning/push protection do GitHub quando disponíveis. Actions são fixadas por SHA; imagens de ferramentas são fixadas por digest; atualizações devem passar por revisão.

