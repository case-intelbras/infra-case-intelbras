import importlib.util
import json
import subprocess
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("check", "scripts/check_tagged_resource.py")
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


class ResourceCheckTests(unittest.TestCase):
    @patch.object(check, "aws_json")
    def test_ignores_terminal_resources(self, aws):
        aws.side_effect = [
            {"Reservations": [{"Instances": [{"State": {"Name": "terminated"}}]}]},
            {"NatGateways": [{"State": "deleted"}]}, {"Volumes": []},
            {"NetworkInterfaces": []}, {"SecurityGroups": []},
            {"KeyMetadata": {"KeyState": "PendingDeletion"}},
        ]
        arns = ["arn:aws:ec2:r:a:instance/i-1", "arn:aws:ec2:r:a:natgateway/n-1",
                "arn:aws:ec2:r:a:volume/v-1", "arn:aws:ec2:r:a:network-interface/eni-1",
                "arn:aws:ec2:r:a:security-group/sg-1", "arn:aws:kms:r:a:key/k-1"]
        self.assertFalse(any(check.confirmed_active(a, "r") for a in arns))

    @patch.object(check, "aws_json")
    def test_active_resources_remain_candidates(self, aws):
        aws.side_effect = [
            {"Reservations": [{"Instances": [{"State": {"Name": "running"}}]}]},
            {"NatGateways": [{"State": "available"}]}, {"Volumes": [{"VolumeId": "v-1"}]},
            {"NetworkInterfaces": [{"NetworkInterfaceId": "eni-1"}]},
            {"SecurityGroups": [{"GroupId": "sg-1"}]}, {"KeyMetadata": {"KeyState": "Enabled"}},
        ]
        arns = ["arn:aws:ec2:r:a:instance/i-1", "arn:aws:ec2:r:a:natgateway/n-1",
                "arn:aws:ec2:r:a:volume/v-1", "arn:aws:ec2:r:a:network-interface/eni-1",
                "arn:aws:ec2:r:a:security-group/sg-1", "arn:aws:kms:r:a:key/k-1"]
        self.assertTrue(all(check.confirmed_active(a, "r") for a in arns))

    @patch.object(check.subprocess, "run")
    def test_access_denied_is_fatal(self, run):
        run.return_value = subprocess.CompletedProcess([], 255, "", "An error occurred (AccessDenied) when calling DescribeVolumes")
        with self.assertRaises(RuntimeError):
            check.aws_json(["ec2", "describe-volumes"])

    def test_persistent_resources_are_excluded(self):
        self.assertFalse(check.confirmed_active("arn:aws:ecr:r:a:repository/app", "r"))
        self.assertFalse(check.confirmed_active("arn:aws:s3:::state-bucket", "r"))

    @patch.object(check, "aws_json", return_value=None)
    def test_deleted_cluster_pod_identity_candidates_are_ignored(self, aws):
        arns = [
            "arn:aws:eks:us-east-1:231000399059:podidentityassociation/intelbras-eks/a-xieoo049rygfsk5jw",
            "arn:aws:eks:us-east-1:231000399059:podidentityassociation/intelbras-eks/a-cuoxmwsu4bipo2av9",
        ]

        self.assertTrue(all(not check.confirmed_active(arn, "us-east-1") for arn in arns))
        self.assertEqual(aws.call_count, 2)
        aws.assert_any_call([
            "eks", "describe-pod-identity-association", "--region", "us-east-1",
            "--cluster-name", "intelbras-eks", "--association-id", "a-xieoo049rygfsk5jw",
        ])

    @patch.object(check, "aws_json")
    def test_active_pod_identity_association_remains_a_candidate(self, aws):
        aws.return_value = {"association": {"associationId": "a-active"}}

        self.assertTrue(check.confirmed_active(
            "arn:aws:eks:us-east-1:231000399059:podidentityassociation/intelbras-eks/a-active",
            "us-east-1",
        ))


if __name__ == "__main__":
    unittest.main()
