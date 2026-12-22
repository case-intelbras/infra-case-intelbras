#!/usr/bin/env python3
"""Validate the non-secret infrastructure configuration before any AWS action."""

from __future__ import annotations

import ipaddress
import sys
import argparse
import re
from pathlib import Path

import yaml


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--allow-placeholders", action="store_true", help="validate structure in CI without enabling AWS execution")
    parser.add_argument("path", nargs="?", default="controlroom.yaml")
    args = parser.parse_args()
    path = Path(args.path)
    with path.open(encoding="utf-8") as stream:
        cfg = yaml.safe_load(stream)
    require(isinstance(cfg, dict), "raiz YAML deve ser um objeto")
    for field in ("project", "environment", "destroy", "aws", "network", "eks", "components", "security", "observability", "terraform", "tags", "iam"):
        require(field in cfg, f"campo obrigatório ausente: {field}")
    require(type(cfg["destroy"]) is bool, "destroy deve ser booleano YAML")
    aws = cfg["aws"]
    require(isinstance(aws.get("account_id"), str) and len(aws["account_id"]) == 12 and aws["account_id"].isdigit(), "aws.account_id deve conter 12 dígitos")
    require(args.allow_placeholders or aws["account_id"] != "000000000000", "substitua o sentinel aws.account_id pelo ID real antes de executar a pipeline")
    require(aws.get("region") == cfg["terraform"]["backend"].get("region"), "região AWS e região do backend devem coincidir")
    require(isinstance(aws.get("region"), str) and re.fullmatch(r"[a-z]{2}(?:-gov)?-[a-z]+-\d", aws["region"]), "aws.region deve ser uma região AWS válida, por exemplo us-east-1")
    azs = aws.get("availability_zones")
    require(isinstance(azs, list) and len(azs) == 2 and len(set(azs)) == 2 and all(isinstance(x, str) and x.startswith(aws["region"]) for x in azs), "informe duas AZs distintas da região configurada")
    net = cfg["network"]
    vpc = ipaddress.ip_network(net["vpc_cidr"], strict=True)
    for key in ("public_subnets", "private_subnets"):
        subnets = net.get(key)
        require(isinstance(subnets, list) and len(subnets) == 2, f"network.{key} deve conter dois CIDRs")
        parsed = [ipaddress.ip_network(item, strict=True) for item in subnets]
        require(all(item.subnet_of(vpc) for item in parsed), f"todos os CIDRs de {key} devem pertencer à VPC")
        require(not parsed[0].overlaps(parsed[1]), f"CIDRs de {key} não podem se sobrepor")
    subnets = [ipaddress.ip_network(x) for x in net["public_subnets"] + net["private_subnets"]]
    require(all(not a.overlaps(b) for i, a in enumerate(subnets) for b in subnets[i + 1 :]), "subnets públicas e privadas não podem se sobrepor")
    nodes = cfg["eks"]["node_group"]
    require(all(type(nodes.get(k)) is int for k in ("min_size", "desired_size", "max_size")), "tamanhos do node group devem ser inteiros")
    require(1 <= nodes["min_size"] <= nodes["desired_size"] <= nodes["max_size"], "workers devem respeitar min_size <= desired_size <= max_size e min_size >= 1")
    components = cfg["components"]
    require(all(type(value) is bool for value in components.values()), "todos os campos de components devem ser booleanos")
    require(all(type(net.get(key)) is bool for key in ("single_nat_gateway",)), "network.single_nat_gateway deve ser booleano")
    require(all(type(cfg["eks"].get(key)) is bool for key in ("endpoint_private_access", "endpoint_public_access")), "flags de endpoint EKS devem ser booleanas")
    require(not components.get("waf", False) or components.get("alb_controller", False), "WAF requer alb_controller")
    require(not components.get("grafana", False) or components.get("prometheus", False), "Grafana requer Prometheus neste projeto")
    require(not components.get("alb_controller", False) or bool(cfg["eks"].get("kubernetes_version")), "alb_controller requer EKS configurado")
    require(cfg["security"].get("workload_identity") == "pod_identity", "este case configura EKS Pod Identity; IRSA não está implementado")
    require(type(cfg["security"].get("parameter_store")) is bool, "security.parameter_store deve ser booleano")
    require(type(cfg["application"].get("gitops_enabled")) is bool, "application.gitops_enabled deve ser booleano")
    require(not cfg["application"]["gitops_enabled"] or components.get("argocd", False), "application.gitops_enabled requer Argo CD")
    require(type(cfg["security"].get("waf_rate_limit")) is int and cfg["security"]["waf_rate_limit"] >= 100, "security.waf_rate_limit deve ser inteiro >= 100")
    observability = cfg["observability"]
    require(type(observability.get("cloudwatch_alerts_enabled")) is bool, "observability.cloudwatch_alerts_enabled deve ser booleano")
    alert_email = observability.get("alert_email", "")
    require(isinstance(alert_email, str), "observability.alert_email deve ser texto")
    require(not observability["cloudwatch_alerts_enabled"] or re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", alert_email) is not None, "observability.alert_email deve ser um endereço válido quando os alertas CloudWatch estiverem habilitados")
    require(isinstance(cfg.get("tags"), dict) and bool(cfg["tags"]), "tags deve ser um mapa não vazio")
    require(type(cfg["terraform"]["backend"].get("use_lockfile")) is bool, "terraform.backend.use_lockfile deve ser booleano")
    for role_key in ("plan_role_name", "apply_role_name", "endpoint_role_name"):
        require(isinstance(cfg["iam"].get(role_key), str) and bool(re.fullmatch(r"[A-Za-z0-9+=,.@_-]{1,64}", cfg["iam"][role_key])), f"iam.{role_key} deve ser um nome IAM válido")
    if cfg["eks"].get("endpoint_public_access"):
        cidrs = cfg["eks"].get("endpoint_public_access_cidrs", [])
        require(cfg["eks"].get("runner_ip_mode") == "per_job_ipv4_32", "endpoint público requer github-runner CIDR mode per_job_ipv4_32")
        for cidr in cidrs:
            parsed = ipaddress.ip_network(cidr, strict=True)
            require(parsed.prefixlen == 32, "CIDR público configurado deve ser um único IPv4 /32")
            require(parsed != ipaddress.ip_network("0.0.0.0/0"), "não permita acesso irrestrito ao endpoint EKS")
    print(f"controlroom válido: projeto={cfg['project']} ambiente={cfg['environment']} destroy={str(cfg['destroy']).lower()}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, TypeError, yaml.YAMLError) as exc:
        print(f"controlroom inválido: {exc}", file=sys.stderr)
        raise SystemExit(1)
