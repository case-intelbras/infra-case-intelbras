<div class="service-hero" markdown>

<span class="service-eyebrow">CASE INTELBRAS · PLATAFORMA AWS</span>

# Infraestrutura como código

Arquitetura, segurança e operação do ambiente Kubernetes que executa a API do case Intelbras.

[Conheça a arquitetura](architecture.md){ .md-button .md-button--primary }
[Como operar](operations.md){ .md-button }

<div class="service-stack">
<span>AWS</span><span>Terraform</span><span>Amazon EKS</span><span>GitHub Actions</span><span>Argo CD</span>
</div>

</div>

<div class="grid cards" markdown>

-   :material-cloud-outline: **Plataforma AWS**

    VPC em duas AZs, EKS privado, ECR, WAF e Parameter Store.

-   :material-git: **Entrega GitOps**

    A imagem é publicada por OIDC; Argo CD acompanha os manifests no repositório da aplicação.

-   :material-shield-check-outline: **Segurança**

    Identidades temporárias, roles por finalidade e segredos fora do Git e do Terraform.

-   :material-chart-box-outline: **Observabilidade**

    Grafana em `/grafana` e Argo CD em `/argocd` no ALB compartilhado; Prometheus interno.

</div>

Este site documenta a infraestrutura como código do case técnico. A configuração não sensível vive no [`controlroom.yaml`](https://github.com/case-intelbras/infra-case-intelbras/blob/main/controlroom.yaml); os workflows do GitHub Actions validam esse arquivo e são o único caminho autorizado para `terraform apply` e `terraform destroy`.

## Arquitetura em uma visão

```mermaid
flowchart TB
  Internet((Internet)) --> WAF[AWS WAF]
  WAF --> ALB[ALB público<br/>criado pelo Load Balancer Controller]
  ALB --> App[Pods da aplicação<br/>EKS em subnets privadas]
  App --> Intelbras[APIs Intelbras<br/>HTTPS via NAT]
  App --> SSM[Parameter Store<br/>SecureString]
  GH[GitHub Actions<br/>OIDC] --> ECR[Amazon ECR]
  GH --> EKS[EKS API<br/>acesso restrito]
  ECR --> App
  Git[Repositório da aplicação] --> Argo[Argo CD autenticado<br/>/argocd]
  ALB --> Argo
  Argo --> App
  EKS --> Nodes[2 workers t3.medium<br/>privados em 2 AZs]
  Nodes --> NAT[NAT Gateway único]
  NAT --> Internet
  App --> Prom[Prometheus]
  Prom --> Grafana[Grafana autenticado via ALB em /grafana]
```

## Fluxos

### Infraestrutura

```mermaid
flowchart LR
  PR[Pull Request] --> Validate[YAML, Gitleaks, fmt, validate, TFLint, IaC scan]
  Push[Push para qualquer branch] --> Validate
  Validate --> HasPR{Push em branch fora de main sem PR aberto?}
  HasPR -->|sim| CreatePR[Abre PR para main]
  HasPR -->|não| Review
  CreatePR --> Review
  Validate --> Review[Revisão e merge]
  Review -. sem apply .-> Main[Branch principal]
  Main --> Manual[workflow_dispatch manual]
  Manual --> Flag{controlroom.destroy}
  Flag -->|false| Plan[Terraform plan]
  Flag -->|true| DestroyPlan[Plan de destruição]
  Plan --> Approve[GitHub Environment: aprovação]
  DestroyPlan --> Approve
  Approve --> Execute[Apply ou destruição ordenada]
```

### GitOps da aplicação

```mermaid
flowchart LR
  Commit[Commit da aplicação] --> Checks[Testes e análise de segurança]
  Checks --> Build[Build da imagem com SHA imutável]
  Build --> ECR[Push no ECR via OIDC]
  ECR --> Manifest[Atualização do manifest Git]
  Manifest --> Argo[Argo CD: auto-sync, self-heal e prune]
  Argo --> EKS[EKS]
```

## Navegação

- [Arquitetura e estados Terraform](architecture.md)
- [Provisionamento e destruição via Actions](operations.md)
- [Identidade, acesso e segredos](security.md)
- [Monitoramento](observability.md)
- [Custos, trade-offs e evolução](costs.md)

> **Aviso de custo:** EKS, NAT Gateway, ALB e workers cobram enquanto estiverem provisionados. Execute operações de ciclo de vida somente pelo workflow manual aprovado e confirme `destroy: true` antes de solicitar destruição.
