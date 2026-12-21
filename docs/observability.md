# Observabilidade

O kube-prometheus-stack instala Prometheus Operator, Prometheus, Grafana, Alertmanager, Node Exporter e Kube State Metrics. Os recursos e retenção são reduzidos para o cluster de laboratório e ficam configuráveis pelo control room. A persistência do Grafana e armazenamento durável de métricas começam desabilitados para reduzir custo.

Prometheus e Grafana ficam internos. Acesso de desenvolvimento e demonstração ocorre por `kubectl port-forward`. Não versionar senhas administrativas.

Dashboards base devem cobrir:

- CPU e memória de nodes e pods;
- disponibilidade, reinícios e réplicas;
- requests/limits e saturação;
- estado e capacidade do HPA;
- tráfego, latência média, P95/P99 e erros HTTP quando a aplicação expuser métricas.

Os quatro sinais de ouro são latência, tráfego, erros e saturação. Métricas específicas dependem da instrumentação da aplicação; o repositório de infraestrutura prepara descoberta por `ServiceMonitor`/`PodMonitor`. Esses recursos devem ser criados junto aos manifests da aplicação.

Validar saúde dos deployments e targets scrapeados após instalação; a pipeline deve falhar se componentes obrigatórios estiverem indisponíveis após tentativas e timeouts razoáveis.
