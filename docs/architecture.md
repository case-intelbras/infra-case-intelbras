# Arquitetura

## AWS

- Região padrão `us-east-1`, duas AZs e subnets públicas/privadas dedicadas.
- Um NAT Gateway serve as subnets privadas para chamadas HTTPS às APIs Intelbras e acesso a endpoints externos. Essa opção reduz custo e cria ponto único de falha.
- EKS com managed node group On-Demand, inicialmente dois `t3.medium` em subnets privadas sem IP público.
- O endpoint do control plane mantém acesso privado e permite acesso público temporário durante cada workflow, limitado ao IPv4 `/32` de saída do job atual. O cleanup desabilita o endpoint público; workers e pods continuam sem IP público.
- ALB público gerenciado exclusivamente pelo AWS Load Balancer Controller a partir de Ingress no repositório da aplicação. Para demonstração, Postman acessa `http://<hostname-do-ALB>/<rota>` na porta 80; nodes e pods permanecem em subnets privadas.
- Terraform cria uma Web ACL regional e suas regras; o Ingress passa o ARN com `alb.ingress.kubernetes.io/wafv2-acl-arn`, deixando a associação ao controller.
- ECR com criptografia, tag imutável, scan e lifecycle. O repositório persiste entre ciclos do laboratório por estado separado.
- Parameter Store usa `SecureString`; o Terraform cria role/associação e policy de leitura para o caminho configurado, mas não cria o parâmetro sem valor nem recebe o token. Um procedimento seguro separado precisa inserir o valor antes da aplicação.

## Estados e ordem

```mermaid
flowchart TD
  Bootstrap[bootstrap: S3 state + GitHub OIDC + roles permanentes]
  Platform[platform: VPC + EKS + IAM + ECR + WAF + parâmetros]
  Addons[addons: Helm + Kubernetes]
  Bootstrap --> Platform --> Addons
```

Bootstrap é administrado e destruído separadamente, nunca pelo workflow de laboratório. `platform` separa os recursos AWS da instalação `addons`, pois os providers Kubernetes e Helm precisam de um cluster acessível e pronto. Na remoção, o fluxo é addons → platform, preservando os recursos persistentes definidos no bootstrap/estado próprio.

O backend usa S3 com versionamento, criptografia, bloqueio público, TLS obrigatório e `use_lockfile = true`. Terraform atual dispõe de locking nativo no S3; DynamoDB para lock está depreciado. [Documentação do backend S3](https://developer.hashicorp.com/terraform/language/backend/s3).

## EKS e componentes

VPC CNI, CoreDNS, kube-proxy e Pod Identity Agent serão EKS managed add-ons, com versões compatíveis com a versão de Kubernetes configurada. O AWS Load Balancer Controller, Argo CD, Metrics Server e kube-prometheus-stack serão instalados via Helm. As versões ficam no control room e devem ser atualizadas juntas após revisão de compatibilidade.

O Kubernetes gerenciado pela AWS tem ciclo de suporte: a versão em extended support eleva a tarifa do control plane. A configuração inicial usa Kubernetes `1.37`, atualmente em standard support conforme calendário EKS consultado em dezembro de 2026. [Ciclo de versões EKS](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html).

## Configuração central

`controlroom.yaml` é a fonte de dados não sensíveis. Terraform carrega o arquivo com `yamldecode(file(...))`; GitHub Actions executa `scripts/validate_controlroom.py`, baseado em PyYAML. A pipeline valida a conta real via STS antes do init do Terraform. Nenhuma credencial ou token deve ser adicionado ao YAML.

O runner GitHub-hosted padrão tem egress variável. A role plan é read-only na AWS e pode ler recursos Kubernetes necessários ao Helm, mas só escreve objetos `.tflock` no state. Uma role separada permite temporariamente o `/32` do runner no endpoint EKS. Após aprovação do Environment, o job apply/destroy assume sua própria role com permissão de mutação. O cleanup tenta fechar o acesso público e o endpoint privado fica ativo.

O repositório da aplicação informado é [`case-intelbras/app-case-intelbras`](https://github.com/case-intelbras/app-case-intelbras). Na inspeção atual ele contém somente `.gitignore` e `README.md`, sem manifests; por isso `application.gitops_enabled` começa em `false`. Argo CD será instalado e a integração declarativa será ativada quando os manifests existirem no caminho configurado.

## Limites da aplicação

Os manifests da aplicação pertencem ao repositório da aplicação. O desenho esperado é duas réplicas, HPA até quatro, requests/limits, probes, PDB, anti-affinity e distribuição topológica. HPA escala pods; não cria workers. Imagens devem usar SHA imutável, não `latest`.
