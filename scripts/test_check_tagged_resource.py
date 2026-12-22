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


if __name__ == "__main__":
    unittest.main()
