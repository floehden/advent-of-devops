# rotation_lambda.py
import boto3
import json
import os

def lambda_handler(event, context):
    secretsmanager = boto3.client('secretsmanager')
    rds = boto3.client('rds')

    secret_arn = event['SecretId']
    token = event['ClientRequestToken']
    step = event['Step']

    if step == "createSecret":
        # Generate new password
        new_password = generate_random_password()

        # Store new version
        secretsmanager.put_secret_value(
            SecretId=secret_arn,
            ClientRequestToken=token,
            SecretString=json.dumps({
                'username': 'dbadmin',
                'password': new_password
            }),
            VersionStages=['AWSPENDING']
        )

    elif step == "setSecret":
        # Update database password
        pending_secret = secretsmanager.get_secret_value(
            SecretId=secret_arn,
            VersionStage='AWSPENDING'
        )

        new_creds = json.loads(pending_secret['SecretString'])

        # Execute password change in database
        execute_password_change(new_creds)

    elif step == "testSecret":
        # Test new credentials
        pending_secret = secretsmanager.get_secret_value(
            SecretId=secret_arn,
            VersionStage='AWSPENDING'
        )

        test_connection(json.loads(pending_secret['SecretString']))

    elif step == "finishSecret":
        # Promote AWSPENDING to AWSCURRENT
        secretsmanager.update_secret_version_stage(
            SecretId=secret_arn,
            VersionStage='AWSCURRENT',
            MoveToVersionId=token,
            RemoveFromVersionId=secretsmanager.describe_secret(
                SecretId=secret_arn
            )['VersionIdsToStages'].get('AWSCURRENT', [None])[0]
        )

    return {
        'statusCode': 200,
        'body': json.dumps('Rotation step completed')
    }
