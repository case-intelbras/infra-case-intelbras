# Intelbras Case — Infraestrutura AWS

Repositório de infraestrutura como código para o case DevOps. A documentação completa e navegável está em [`docs/`](docs/index.md) e é publicada como GitHub Pages via MkDocs Material.

## Regra do ciclo de vida

`terraform apply` e `terraform destroy` são exclusivos do workflow manual **Infrastructure lifecycle** do GitHub Actions, com OIDC, verificação da conta configurada e aprovação por GitHub Environment. Não executar essas operações localmente. Pull Requests validam código e nunca aplicam mudanças.

Antes de executar o workflow, confirme que o ID da conta em [`controlroom.yaml`](controlroom.yaml) corresponde à conta AWS configurada no bootstrap/OIDC e proteja os GitHub Environments `infrastructure-apply` e `infrastructure-destroy` com revisores obrigatórios. O repositório da aplicação ainda precisa publicar manifests no caminho `kubernetes` antes de habilitar o sync do Argo CD.

O bootstrap inicial pode ser criado com o template [`bootstrap/github-oidc-state.yaml`](bootstrap/github-oidc-state.yaml). Ele cria OIDC, bucket persistente de state e roles OIDC separadas para infraestrutura e push da aplicação no ECR; não cria a VPC nem o EKS.

## Documentação

- [Site do projeto e diagramas](docs/index.md)
- [Arquitetura, Terraform e estados](docs/architecture.md)
- [Operação pelo GitHub Actions](docs/operations.md)
- [Segurança](docs/security.md)
- [Observabilidade](docs/observability.md)
- [Custos e trade-offs](docs/costs.md)

## Estrutura

```text
.github/workflows/  CI, lifecycle manual e publicação do Pages
terraform/           estados separados platform/addons/persistent e módulos reutilizáveis
scripts/            validação do controlroom.yaml
docs/               conteúdo do site GitHub Pages
controlroom.yaml    fonte central não sensível
```

## Aviso de custos

EKS, EC2, NAT Gateway, ALB, WAF e IPv4 público geram cobrança durante sua existência. A flag `destroy` seleciona o fluxo da pipeline, não desliga recursos via Terraform. Consulte [estimativa e premissas](docs/costs.md).
