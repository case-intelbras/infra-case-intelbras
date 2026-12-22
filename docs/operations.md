# Operação pelo GitHub Actions

## Regra operacional

`terraform apply` e `terraform destroy` só podem ser executados pelos workflows do GitHub Actions. Não execute esses comandos localmente. A pipeline é iniciada por `workflow_dispatch`, confere conta e configuração, gera plano e requer aprovação de um GitHub Environment protegido antes de qualquer alteração que gere custo ou destrua recursos. Pull Requests nunca aplicam mudanças.

## Bootstrap inicial

O bootstrap da conta pessoal `231000399059` é uma stack CloudFormation separada do ciclo de vida do laboratório. Ela fornece o OIDC do GitHub, state S3/KMS e roles separadas para plan, apply, acesso temporário ao endpoint EKS e publicação no ECR. Não cria VPC nem EKS. Crie a stack uma vez pelo console em `us-east-1`, usando [`bootstrap/github-oidc-state.yaml`](https://github.com/case-intelbras/infra-case-intelbras/blob/main/bootstrap/github-oidc-state.yaml) e a capacidade `CAPABILITY_NAMED_IAM`. A identidade que cria a stack precisa de permissões para IAM/OIDC, S3 e KMS.

Os outputs da stack incluem bucket e ARNs das roles. O nome do bucket já corresponde ao `controlroom.yaml`: `intelbras-case-tfstate-231000399059-us-east-1`. O bucket e a chave KMS têm `DeletionPolicy: Retain` e não são removidos ao destruir o laboratório nem ao excluir a stack; a remoção completa exigirá um procedimento de teardown separado, após preservar o state. A chave KMS continua gerando custo enquanto existir.

Ao atualizar uma stack bootstrap existente, configure `ApplicationParameterPath` com o mesmo valor de `security.parameter_path` no `controlroom.yaml`. Isso concede à role apply/destroy acesso somente ao parâmetro que a pipeline cria.

O bootstrap também fornece à role apply/destroy permissões para o tópico SNS, métricas e alarmes CloudWatch, e descoberta do ALB/target group. Ao publicar essas alterações, atualize a stack bootstrap existente antes de executar a pipeline; isso atualiza somente IAM, sem aplicar ou destruir o laboratório.

A role de infraestrutura permite ações amplas nos serviços necessários ao Terraform e criação/gestão de roles IAM com prefixo `intelbras-*`, além do acesso ao state. Isso evita `AdministratorAccess`, mas ainda é uma permissão forte para a conta; use uma conta dedicada ao case e revise as permissões antes de criar a stack. A role ECR da aplicação só pode obter token ECR e publicar no repositório configurado.

Configurar no GitHub os Environments `infrastructure-apply` e `infrastructure-destroy` com revisores obrigatórios e branch `main`. A role apply só aceita tokens OIDC desses Environments; a role plan aceita somente a branch `main`. Não criar access keys.

## Configurar o control room

1. Confirme que `aws.account_id` é `231000399059` e corresponde à conta AWS configurada no bootstrap.
2. O workflow descobre o IPv4 de saída do runner atual e permite somente esse `/32` durante o job; não configure CIDR amplo no YAML.
3. O repositório `case-intelbras/app-case-intelbras` publica os manifests em `kubernetes/`; confirme que a tag da imagem imutável existe no ECR antes de atualizar o `image` do Deployment.
4. Revise região, AZs, CIDRs, tamanhos, versões e dependências.
5. Mantenha `destroy: false` para provisionar/atualizar.

Os valores exemplo são intencionalmente bloqueados pelo validador até serem substituídos. A flag `destroy` não deve ser alterada para iniciar uma execução por commit: commits não acionam o workflow principal.

O endpoint público do EKS é habilitado somente durante um job e limitado a seu IPv4 `/32`; o endpoint privado permanece habilitado. Se a execução for interrompida, o cleanup `if: always()` tenta desabilitar o acesso público.

## Provisionar ou atualizar

1. Execute manualmente **Infrastructure lifecycle** na branch protegida.
2. O workflow valida YAML, conta AWS e estado atual, gera plano legível nos logs e produz um resumo IA sem valores de atributos.
3. Revise os planos de plataforma/ECR e o artifact protegido de curta duração. O job de execução aguarda aprovação em `infrastructure-apply`, assume a role apply e aplica exatamente esses planos.
4. Depois que o EKS existe, um job com a role plan gera e registra o plano dos add-ons. O job que os aplica pede uma segunda aprovação no mesmo Environment, pois esse plano só pode ser calculado após a criação do cluster.
5. A validação verifica componentes, nodes e identities; com GitOps habilitado, aguarda o Deployment, o ALB e consulta `/health` pelo endereço público.
6. Após a aplicação responder, o workflow configura alarmes nativos do ALB no CloudWatch e solicita a inscrição do endereço `observability.alert_email` no SNS. Confirme o e-mail da AWS para receber os avisos.
7. Consulte os outputs e resumos na execução; não são publicados segredos.

## Destruir

1. Em alteração revisada, configure `destroy: true`; esse commit por si só não dispara remoção.
2. Inicie manualmente o workflow e confira conta, ambiente e flag exibidos.
3. Revise o plano de destruição nos logs e no artifact de curta duração, inclusive o que será preservado. O job destrutivo aguarda aprovação em `infrastructure-destroy` antes de assumir a role de apply/destroy.
4. Só depois da aprovação o workflow destrói `addons` e então `platform`. Antes de iniciar qualquer destruição, ele remove o security group temporário `cloudshell-eks-access` e as regras que o referenciam. Se esse grupo ainda estiver associado a uma ENI, a VPC environment do CloudShell precisa ser excluída pela interface do CloudShell antes de reiniciar o destroy; a pipeline para antes de remover recursos para evitar um timeout posterior na VPC. A aplicação Argo CD, o release servidor do Argo CD e o release de monitoring são removidos antes do AWS Load Balancer Controller. O workflow aguarda todos os Ingresses e `TargetGroupBindings` sumirem antes de destruir a plataforma; assim, o controller finaliza o ALB compartilhado e os target groups antes de ser removido. Se houver finalizers travados ou bindings restantes, o destroy para antes de remover EKS/VPC. A destruição da plataforma também remove a access entry EKS e a role `eks-viewer`, além do tópico SNS e sua chave KMS; o workflow apaga os alarmes antes do tópico.
5. A verificação pós-destroy usa tags somente para encontrar candidatos e confirma instâncias, NAT Gateways, volumes, ENIs, security groups, chaves KMS e associações EKS Pod Identity nas APIs nativas. Associações cujo cluster já foi removido são descartadas mesmo que ainda apareçam temporariamente na API de tags. Estados terminais e recursos persistentes (ECR, bucket/chave de state e OIDC do bootstrap) não bloqueiam a conclusão; erros de permissão continuam falhando o job.
6. Revise no resumo eventuais resíduos e custos. ECR pode ser removido somente por procedimento explícito separado.

Os testes simulados do verificador podem ser executados com `python3 -m unittest scripts/test_check_tagged_resource.py` e não fazem chamadas AWS.

Depois de uma execução de apply bem-sucedida, preencha o `SecureString` criado pela pipeline via AWS Systems Manager, substituindo `PENDING_MANUAL_SECRET`; novas execuções da pipeline preservam o valor existente. O parâmetro não é removido pelo destroy do laboratório e deve ser excluído manualmente se não for mais necessário.

Planos Terraform podem conter dados sensíveis. Devem ser artifacts privados, com retenção curta e acesso restrito ao workflow aprovado. O plano que será aplicado deve corresponder ao commit e à configuração validados. O plano legível aparece nos logs e no artifact por um dia. A role plan só escreve objetos `.tflock` para o locking S3, além de ler state e metadados AWS. Uma role de endpoint separada altera temporariamente o acesso de rede do cluster.

## Acesso a interfaces

- Para chamar a API da aplicação no Postman, use `http://<hostname-do-ALB>/<rota-da-aplicação>`. O hostname aparece no campo `ADDRESS` de `kubectl get ingress -n <namespace-da-aplicação>` depois que o Argo CD sincronizar o Ingress. O ALB é público e atende HTTP na porta 80 para demonstração; o endpoint do control plane do EKS pode continuar fechado ao público. Não envie tokens nem dados sensíveis por essa URL.
- Grafana fica em `http://<hostname-do-ALB>/grafana/`, no mesmo ALB da aplicação. O ALB remove o prefixo `/grafana` antes de encaminhar a requisição ao Grafana. O hostname é o `ADDRESS` do Ingress `intelbras-app` ou do Ingress no namespace `monitoring`. A autenticação do Grafana continua habilitada; obtenha a senha inicial do Secret `monitoring-grafana` no namespace `monitoring` com acesso Kubernetes autorizado.
- Para inspecionar workloads, a infraestrutura cria a role `intelbras-case-lab-eks-viewer`, confiada à conta root, e uma access entry EKS com `AmazonEKSViewPolicy`. A access entry é associada à role, e o `kubectl` usa credenciais STS temporárias ao assumir essa role; não são necessárias access keys. EKS access entries são criadas para identidades IAM como roles e users, então a role permite ao root entrar sem tentar cadastrar o root diretamente. Use o ARN `eks_human_viewer_role_arn` impresso pela pipeline:

  ```bash
  aws eks update-kubeconfig \
    --region us-east-1 \
    --name intelbras-eks \
    --role-arn "<eks_human_viewer_role_arn>"
  kubectl get pods -A
  ```

- A role de viewer concede leitura de workloads, mas não substitui conectividade ao endpoint EKS. A pipeline fecha o endpoint público ao terminar. Antes do `kubectl`, habilite temporariamente o endpoint somente para o IPv4 atual do CloudShell com `RUNNER_PUBLIC_CIDR="<IPv4>/32" bash scripts/update_eks_endpoint_access.sh enable intelbras-eks us-east-1`; ao terminar, execute o mesmo comando com `disable`. Faça essa alteração enquanto a sessão AWS ainda usa a identidade root. Não use CIDRs amplos.
- Argo CD fica acessível em `http://<hostname-do-ALB>/argocd/`; o ALB remove `/argocd` antes de encaminhar ao serviço. A autenticação do Argo CD permanece ativa. A senha inicial está no Secret `argocd-initial-admin-secret`, no namespace `argocd`; depois do primeiro login, troque-a. Para usar a CLI por HTTP e pelo mesmo caminho, configure `argocd login <hostname-do-ALB> --plaintext --grpc-web --grpc-web-root-path /argocd`.
- Prometheus continua sem Ingress público. O acesso Kubernetes pela role de viewer é somente leitura. Não versionar senhas administrativas do Grafana ou Argo CD.
- O acesso Kubernetes exige IAM e autorização EKS/RBAC. Em produção, usar endpoint privado e executar operações a partir de rede confiável, como runner privado na VPC. O endpoint público do laboratório fica desabilitado após cada workflow.

O bootstrap e sua role não são destruídos por `controlroom.yaml`. Destruir o bootstrap exige processo separado, revisão de dependências e preservação/backup dos estados.
