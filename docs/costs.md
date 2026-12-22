# Custos, decisões e evolução

## Estimativa de referência

Estimativa ilustrativa em USD para us-east-1, duas `t3.medium` Linux, EKS `1.37` em suporte padrão, um NAT, um ALB, WAF e três IPv4 públicos considerados (um NAT e dois endereços do ALB). Assume ALB no mínimo sem LCUs, tráfego muito baixo e dois volumes gp3 de 20 GiB. Valores são lista pública consultada em dezembro de 2026; calculador oficial deve ser revisado antes da apresentação.

| Item | Aproximação |
|---|---:|
| EKS standard support | US$ 0,10/h |
| 2 × t3.medium | US$ 0,0836/h |
| NAT Gateway | US$ 0,045/h + US$ 0,045/GB processado |
| ALB base | US$ 0,0225/h + LCU variável |
| WAF atual até 31/01/2027 | cerca de US$ 0,011/h + US$ 0,60/milhão de requests (1 ACL, 2 regras, 1 managed rule group) |
| IPv4 (3 endereços assumidos) | US$ 0,015/h |
| EBS gp3 (40 GiB) | cerca de US$ 3,20/mês |
| KMS customer-managed key do state | US$ 1/mês + requests; primeira e segunda rotação automática acrescentam US$ 1/mês cada |
| ECR | cerca de US$ 0,10/GB-mês |
| S3 Standard para state | cerca de US$ 0,023/GB-mês, além de requests |
| Saída para internet | em geral US$ 0,09/GB após franquias/tiers aplicáveis; 100 GB/mês de saída gratuitos agregados conforme regras AWS atuais |

Com essas suposições, a parcela do laboratório ligado fica perto de US$ 0,277/h antes do tráfego e do armazenamento. A chave KMS persistente acrescenta aproximadamente US$ 0,0014/h quando normalizada em 720 horas; com 40 GiB de EBS mantidos, o total equivalente fica perto de US$ 0,283/h. O EBS permanece cobrado enquanto os volumes existirem, inclusive se a clusterização não estiver atendendo tráfego.

| Uso | Horas | Infra horária aproximada | EBS + chave KMS por 30 dias, se mantidos |
|---|---:|---:|---:|
| 1 hora/dia × 5 dias | 5 | US$ 1,39 | até US$ 4,20 |
| 1 hora/dia × 30 dias | 30 | US$ 8,32 | até US$ 4,20 |
| 8 horas/dia × 30 dias | 240 | US$ 66,53 | até US$ 4,20 |
| 24 horas/dia × 30 dias | 720 | US$ 199,58 | até US$ 4,20 |

Valores não incluem transferência de dados de saída, processamento NAT, LCUs, logs, ECR além do armazenamento estimado, nem variabilidade de endereços/tempo de associação. A chave KMS bootstrap é persistente e cobra mesmo com o laboratório destruído. Em 01/02/2027, o WAF muda para cobrança de US$ 0,01 por hora por recurso protegido mais requests, sem cobrança por ACL/regras; com um ALB, a parcela horária do laboratório cai cerca de US$ 0,001. EKS, EC2, NAT, ALB, WAF e IPv4 são majoritariamente proporcionais ao tempo provisionado; NAT/ALB/WAF têm componentes de volume; ECR, S3 e EBS dependem de armazenamento. A remoção completa de EKS reduz custos, mas ECR persistente, state bucket, chave KMS e imagens continuam gerando cobranças. Dados para APIs Intelbras passam pelo NAT e podem gerar tanto processamento NAT quanto saída internet.

O laboratório também cria quatro alarmes CloudWatch e um tópico SNS para e-mail quando o ALB está provisionado. Esses recursos têm cobrança pequena por alarme/notificação; não habilitamos Container Insights.

O tópico SNS usa uma chave KMS customer-managed separada para que o CloudWatch possa publicar notificações criptografadas. Essa chave acrescenta aproximadamente US$ 1/mês enquanto o laboratório estiver provisionado; a chave é programada para exclusão no destroy.

Fontes oficiais: [EKS](https://aws.amazon.com/eks/pricing/), [NAT/IPv4](https://aws.amazon.com/vpc/pricing/), [ALB](https://aws.amazon.com/elasticloadbalancing/pricing/), [WAF](https://aws.amazon.com/waf/pricing/), [ECR](https://aws.amazon.com/ecr/pricing/), [S3](https://aws.amazon.com/s3/pricing/), [KMS](https://aws.amazon.com/kms/pricing/), [transferência EC2](https://aws.amazon.com/ec2/pricing/on-demand/), [gp3](https://docs.aws.amazon.com/prescriptive-guidance/latest/optimize-costs-microsoft-workloads/ebs-migrate-gp3.html).

## Trade-offs

- Um NAT único reduz o custo, mas é ponto único de falha para as duas AZs. Produção pode adotar um NAT por AZ e rotas locais por AZ.
- `t3.medium` oferece 2 vCPU e 4 GiB; Prometheus, Grafana e aplicação juntos podem pressionar a memória. O perfil pequeno reduz recursos, mas precisa ser verificado com a aplicação real.
- HTTP no ALB limita o uso a demonstração sem dados sensíveis. Produção deve usar HTTPS, certificado e domínio apropriado.
- ECR permanece para reutilizar imagens entre ciclos de laboratório; lifecycle remove imagens antigas. Remoção definitiva requer alterar a persistência e executar workflow destrutivo específico após aprovação.
- O HPA não provisiona capacidade de node. Cluster Autoscaler/Karpenter é possível depois, se a carga justificar custo e complexidade.

## Próximas melhorias de produção

NAT por AZ, HTTPS com domínio e certificado, endpoint Kubernetes privado com runners privados, estratégia de logs/auditoria e retenção, storage durável para métricas, alertas revisados, autoscaling de nodes conforme necessidade, orçamento e alarmes de custo, recuperação de state testada e política de upgrade de EKS/add-ons.
