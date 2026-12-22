# Observabilidade

O kube-prometheus-stack instala Prometheus Operator, Prometheus, Grafana, Alertmanager, Node Exporter e Kube State Metrics. Os recursos e retenção são reduzidos para o cluster de laboratório e ficam configuráveis pelo control room. A persistência do Grafana e armazenamento durável de métricas começam desabilitados para reduzir custo.

## Alertas do CloudWatch

O root de plataforma cria um tópico SNS criptografado com uma chave KMS customer-managed e o fluxo de add-ons configura alarmes CloudWatch depois que o healthcheck da aplicação e o ALB passam. O endereço de destino vem de `observability.alert_email`. Na primeira execução, confirme a assinatura SNS pelo link enviado ao e-mail; enquanto estiver pendente, os alarmes existem, mas as notificações ainda não chegam.

Os alarmes usam métricas nativas do namespace `AWS/ApplicationELB`, sem Container Insights nem agente adicional:

- cinco erros 5xx gerados pelo ALB em cinco minutos;
- cinco erros 5xx gerados pelos targets da aplicação em cinco minutos;
- ao menos um target não saudável por dois minutos consecutivos;
- latência p95 do target acima de dois segundos em dois períodos consecutivos de cinco minutos.

Cada alarme envia e-mail ao entrar em `ALARM` e ao recuperar para `OK`. O workflow remove esses alarmes no destroy antes de apagar o tópico SNS. Nenhuma métrica de pod ou container é coletada pelo CloudWatch nessa configuração.

Ao configurar os alarmes, o script associa o target group à aplicação pelo `TargetGroupBinding` do Service indicado no Ingress `intelbras-app` e confirma que ele pertence ao ALB esperado. Assim, o target group do Grafana no ALB compartilhado não entra nas métricas de saúde da API. No destroy, os dois Ingresses e seus `TargetGroupBindings` são removidos enquanto o controller ainda está ativo; o workflow espera essa limpeza antes de remover a plataforma.

Prometheus permanece interno. Grafana mantém seu Service privado e pode ser acessado externamente somente pelo ALB compartilhado da aplicação, em `/grafana/`, com autenticação do Grafana ativa. O ALB reescreve esse prefixo para a raiz esperada pelo Grafana. Argo CD também usa o ALB, em `/argocd/`, com autenticação ativa e `basehref` configurado. Não versionar senhas administrativas.

Dashboards base devem cobrir:

- CPU e memória de nodes e pods;
- disponibilidade, reinícios e réplicas;
- requests/limits e saturação;
- estado e capacidade do HPA;
- tráfego, latência média, P95/P99 e erros HTTP quando a aplicação expuser métricas.

Os quatro sinais de ouro são latência, tráfego, erros e saturação. Métricas específicas dependem da instrumentação da aplicação; o repositório de infraestrutura prepara descoberta por `ServiceMonitor`/`PodMonitor`. Esses recursos devem ser criados junto aos manifests da aplicação.

Validar saúde dos deployments e targets scrapeados após instalação; a pipeline deve falhar se componentes obrigatórios estiverem indisponíveis após tentativas e timeouts razoáveis.
