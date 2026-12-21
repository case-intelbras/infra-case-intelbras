# Operação pelo GitHub Actions

## Regra operacional

`terraform apply` e `terraform destroy` só podem ser executados pelos workflows do GitHub Actions. Não execute esses comandos localmente. A pipeline é iniciada por `workflow_dispatch`, confere conta e configuração, gera plano e requer aprovação de um GitHub Environment protegido antes de qualquer alteração que gere custo ou destrua recursos. Pull Requests nunca aplicam mudanças.

## Bootstrap inicial

Antes da primeira execução da pipeline, um administrador AWS autorizado deve criar a stack CloudFormation [`bootstrap/github-oidc-state.yaml`](https://github.com/case-intelbras/infra-case-intelbras/blob/main/bootstrap/github-oidc-state.yaml) pelo console. A stack registra o GitHub como provedor OIDC, cria o bucket S3 versionado e criptografado com uma chave KMS customer-managed retida, uma role de plan somente leitura, uma role de apply/destroy, uma role restrita à abertura temporária do endpoint EKS e uma role separada para publicação de imagens. Não provisiona VPC nem EKS; a chave KMS persistente tem cobrança mensal mesmo quando o laboratório é destruído.

No console: selecione `us-east-1`, escolha **Create stack → With new resources (standard)**, carregue o arquivo e reconheça a capacidade `CAPABILITY_NAMED_IAM`. A identidade que cria a stack precisa de permissões administrativas para IAM/OIDC, S3 e KMS.

Revise os parâmetros `GitHubOwner`, `InfrastructureRepository`, `ApplicationRepository`, `MainBranch`, `ECRRepositoryName` e `EKSClusterName` antes de criar a stack. Os padrões assumem `case-intelbras/infra-case-intelbras` e `case-intelbras/app-case-intelbras`. Guarde os outputs das roles e do bucket; não compartilhe credenciais, pois a autenticação usa OIDC. Atualize `terraform.backend.bucket_name` no `controlroom.yaml` com o nome de bucket retornado. O bucket tem `DeletionPolicy: Retain` e deve permanecer fora do ciclo de destruição do laboratório.

A role de infraestrutura permite ações amplas nos serviços necessários ao Terraform e criação/gestão de roles IAM com prefixo `intelbras-*`, além do acesso ao state. Isso evita `AdministratorAccess`, mas ainda é uma permissão forte para a conta; use uma conta dedicada ao case e revise as permissões antes de criar a stack. A role ECR da aplicação só pode obter token ECR e publicar no repositório configurado.

Configurar no GitHub os Environments `infrastructure-apply` e `infrastructure-destroy` com revisores obrigatórios e branch `main`. A role apply só aceita tokens OIDC desses Environments; a role plan aceita somente a branch `main`. Não criar access keys.

## Configurar o control room

1. Atualize `aws.account_id` com a conta AWS alvo.
2. O workflow descobre o IPv4 de saída do runner atual e permite somente esse `/32` durante o job; não configure CIDR amplo no YAML.
3. O repositório configurado é `case-intelbras/app-case-intelbras`; confirme que ele contém manifests no caminho `kubernetes` antes de habilitar `application.gitops_enabled`.
4. Revise região, AZs, CIDRs, tamanhos, versões e dependências.
5. Mantenha `destroy: false` para provisionar/atualizar.

Os valores exemplo são intencionalmente bloqueados pelo validador até serem substituídos. A flag `destroy` não deve ser alterada para iniciar uma execução por commit: commits não acionam o workflow principal.

O endpoint público do EKS é habilitado somente durante um job e limitado a seu IPv4 `/32`; o endpoint privado permanece habilitado. Se a execução for interrompida, o cleanup `if: always()` tenta desabilitar o acesso público.

## Provisionar ou atualizar

1. Execute manualmente **Infrastructure lifecycle** na branch protegida.
2. O workflow valida YAML, conta AWS e estado atual, gera plano legível nos logs e produz um resumo IA sem valores de atributos.
3. Revise os planos de plataforma/ECR e o artifact protegido de curta duração. O job de execução aguarda aprovação em `infrastructure-apply`, assume a role apply e aplica exatamente esses planos.
4. Depois que o EKS existe, um job com a role plan gera e registra o plano dos add-ons. O job que os aplica pede uma segunda aprovação no mesmo Environment, pois esse plano só pode ser calculado após a criação do cluster.
5. A validação verifica componentes, nodes e identities.
6. Consulte os outputs e resumos na execução; não são publicados segredos.

## Destruir

1. Em alteração revisada, configure `destroy: true`; esse commit por si só não dispara remoção.
2. Inicie manualmente o workflow e confira conta, ambiente e flag exibidos.
3. Revise o plano de destruição nos logs e no artifact de curta duração, inclusive o que será preservado. O job destrutivo aguarda aprovação em `infrastructure-destroy` antes de assumir a role de apply/destroy.
4. Só depois da aprovação o workflow desliga auto-sync do Argo CD, remove recursos Kubernetes/controller, destrói `addons` e então `platform`.
5. Verifica recursos do ambiente por state, nomes e tags. O bootstrap e ECR persistente não são apagados.
6. Revise no resumo eventuais resíduos e custos. ECR pode ser removido somente por procedimento explícito separado.

Planos Terraform podem conter dados sensíveis. Devem ser artifacts privados, com retenção curta e acesso restrito ao workflow aprovado. O plano que será aplicado deve corresponder ao commit e à configuração validados. O plano legível aparece nos logs e no artifact por um dia. A role plan só escreve objetos `.tflock` para o locking S3, além de ler state e metadados AWS. Uma role de endpoint separada altera temporariamente o acesso de rede do cluster.

## Acesso a interfaces

- Para chamar a API da aplicação no Postman, use `http://<hostname-do-ALB>/<rota-da-aplicação>`. O hostname aparece no campo `ADDRESS` de `kubectl get ingress -n <namespace-da-aplicação>` depois que o Argo CD sincronizar o Ingress. O ALB é público e atende HTTP na porta 80 para demonstração; o endpoint do control plane do EKS pode continuar fechado ao público. Não envie tokens nem dados sensíveis por essa URL.
- Argo CD, Grafana e Prometheus não têm ingress público. `kubectl port-forward` só funciona a partir de uma máquina com acesso ao endpoint privado ou enquanto o acesso público temporário do runner estiver aberto; o workflow fecha esse acesso ao terminar. Como runners GitHub-hosted padrão são efêmeros, esta configuração não oferece uma sessão interativa confiável para port-forward local. Para demonstrações interativas, use um runner de acesso na VPC ou planeje uma janela aprovada que permita temporariamente o IP do operador, seguida de remoção. Não versionar senha administrativa.
- O acesso Kubernetes exige IAM e autorização EKS/RBAC. Em produção, usar endpoint privado e executar operações a partir de rede confiável, como runner privado na VPC. O endpoint público do laboratório fica desabilitado após cada workflow.

O bootstrap e sua role não são destruídos por `controlroom.yaml`. Destruir o bootstrap exige processo separado, revisão de dependências e preservação/backup dos estados.
