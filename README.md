# AWS RDS DB Resource Manager

Helps launching and managing DB instances and clusters at scale. Particularly useful to launch multiple test DB resources along with EC2 clients this are mapped to the DB instance subnet, security group programmatically for low network latency and correct network access between clients and DB instances.

## Installation
1. Install the AWS CLI tools
[https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html#getting-started-install-instructions](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html#getting-started-install-instructions) 

2. Setup AWS CLI credentials for your account
[https://docs.aws.amazon.com/cli/latest/userguide/getting-started-quickstart.html#getting-started-quickstart-new](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-quickstart.html#getting-started-quickstart-new)


3. Download the script(s) to your $HOME:
 - manage_db_resources.sh
 - .manage_db_resources_secrets.sh

4. Customize the secrets file

```
vim $HOME/.manage_db_resources_secrets.sh

chown +x $HOME/.manage_db_resources_secrets.sh
chmod 700 $HOME/.manage_db_resources_secrets.sh

```

Eg: 

```
#!/bin/sh

 # Set the following environment variables to match your environment and needs
export PGUSER=$USER
export PGPASSWORD=$PASSWORD
export PGPORT=$PORT
export AWS_ACCOUNT_ID=$ACCOUNT_ID
export EM_ROLE=rds-monitoring-role
 
 # PI Keys are per region so this is a bit messy, if you add regions here there is a case statement below which needs updating
export USW2_PI_KEY="$KEY"
export USE1_PI_KEY=""
export USE2_PI_KEY=""
export EUW1_PI_KEY=""
export EUW2_PI_KEY=""
export APSE1_PI_KEY=""
export APSE2_PI_KEY=""
```

## Usage

### Launching and mapping EC2 clients to DB resources
Create and map an EC2 driver instance to 1 or more specified DB instances or clusters, this is useful when a manual benchmark is required. This programmatically determines which VPC, subnet and security group that the DB instance or cluster writer instance is using and launches the client(s) in the same VPC, subnet and security group.

For example, in the below image we attempt to highlight that each ec2 instance which was created using the --ec2_client command mapped to a matching DB resource in the correct VPC, subnet and security group and also named the ec2 instances based on the DB instance to avoid confusion. 

![ec2_client_mapping_image](img/map_ec2_client_to_cluster_writer.gif?raw=true)

```
$ ./manage_db_resources.sh --create-ec2
Which RDS region (default ap-southeast-2) ?
Enter the DB instance identifiers separated by space: mssysm-ecqoz-14-taz-repl-disabled-1-instance-1 mssysm-wogsp-14-taz-repl-enabled-1-instance-1
Enter the AWS PROD region name where you want the client launched: us-west-2
Enter the EC2 instance type for the client: db.t3.micro
Specify the ID of the AMI you wish to use, if none script will launch using the latest Amazon Linux 2 AMI for the region:
Select architecture (arm64 or x86_64): arm64
Enter the name of the keypair that you wish to use: testkey
Are you targetting a Aurora or TAZ cluster identifier? (y / default: n):
Are you targetting a Aurora or TAZ cluster identifier? (y / default: n):
The following instances will be created:
Creating EC2 instance for mssysm-ecqoz-14-taz-repl-disabled-1-instance-1... EC2 Type: db.t3.micro AMI: ami-01934fb72192cbf2e will be launched into Subnet: subnet-5e437a2a, Security Group: sg-ccfd1ca9
Creating EC2 instance for mssysm-wogsp-14-taz-repl-enabled-1-instance-1... EC2 Type: db.t3.micro AMI: ami-01934fb72192cbf2e will be launched into Subnet: subnet-5e437a2a, Security Group: sg-ccfd1ca9
Continue? (y, default: n) n
Operation cancelled by user.

```


### Launching 1 or more test DB instance or clusters at scale.

```
$ ./manage_db_resources.sh —create
Which RDS region (default ap-southeast-2) ? ap-southeast-2
DB instance type (default db.t3.micro) : db.r6gd.4xlarge
DB engine (default postgres, aurora-postgresql): postgres
DB engine version: 14.99
Enter DB Subnet Group to use (default: default): default
Storage type (default gp2, io1): io1
Storage size: 100
Enable Enhanced Monitoring and Performance Insights (y/ default n): n
Do you want to enable MAZ or TAZ ? (y/ default n): y
Enable HA Multi-AZ, supported options maz or taz (maz/taz): taz
Use an existing custom parameter group? (y / default n): n
Single string text description: taz-repl-disabled
Number of test instances to create (default 1) : 6
Do you want to persist the test instances? (y/default n): n
Preparing to launch the following resources: 6 instance(s) of type db.r6gd.4xlarge for engine postgres version 14.99 in region ap-southeast-2, do you wish to continue?
Continue? (y/n): n
Exiting per user request, nothing created

```

### Listing existing DB resources per region

```

$ ./manage_db_resources.sh —list | head
########################################################################
                                                                     #
                      Listing DB instances
                                                                     #
########################################################################
RDS_REGION: --region us-west-2 --endpoint https://rds-ap-southeast-2.amazon.com

mssysm-ecqoz-14-taz-repl-disabled-1-instance-1  available       db.r6gd.4xlarge 14.99   mssysm-ecqoz-14-taz-repl-disabled-1-instance-1.cbao5rq9s5lf.us-west-2-ap-southeast-2.rds.amazonaws.com

```

### Stopping and Starting a resource

```
$ ./manage_db_resources.sh --stop
Which RDS region (default ap-southeast-2) ? ap-southeast-2
Stopping clusters or instances? (default instance, cluster) instance
Enter DB instance or cluster identifier(s): mssysm-ecqoz-14-taz-repl-disabled-1-instance-1
#######################################################################################################
#                                                                                                     #
#                         STOPPING DB RESOURCES                                                       #

IMPACTED REGION IS: --region us-west-2 --endpoint https://rds-ap-southeast-2.amazon.com

Instances to be STOPPED:
mssysm-ecqoz-14-taz-repl-disabled-1-instance-1

#######################################################################################################

Are you sure you wish to continue and STOP these resources? n
INFO: Exiting per user request, nothing changed

```

### Deleting DB resources

```
$ ./manage_db_resources.sh --delete
Which RDS region (default ap-southeast-2) ? ap-southeast-2
Deleting clusters or instances? (default instance, cluster) instance
Enter DB instance or cluster identifier(s): mssysm-ecqoz-14-taz-repl-disabled-1-instance-1
#######################################################################################################
#                                                                                                     #
#                         WARNING WARNING WARNING - This is DESCTRUCTIVE                              #
#                                                                                                     #
#        WARNING: The following list of DB resources are going to be deleted with no backup           #
IMPACTED REGION IS: --region us-west-2 --endpoint https://rds-ap-southeast-2.amazon.com

Instances marked for death:
mssysm-ecqoz-14-taz-repl-disabled-1-instance-1

#######################################################################################################

Are you sure you wish to continue and permanently delete these resources? n
INFO: Exiting per user request, nothing deleted

```

### Running a frugality check across all PROD RDS and EC2 regions plus RDS non-prod regions ap-southeast-2 and Mammoth

```
./manage_db_resources.sh --frugal
Checking Production regions for running resources
===================================================
Checking region: ap-northeast-1 for running DB and EC2 resources

Checking region: ap-northeast-2 for running DB and EC2 resources
etc etc
Region: us-west-2, contains following running DB resources:
------------------------------------------------------------
apg-serverless-v2-cluster-instance-1-us-west-2a db.serverless   available

Region: us-west-2, contains following running EC2 resources:
------------------------------------------------------------
i-0084d651f58de6894     t2.nano      running

Checking Development regions for running resources
===================================================
Checking region: us-west-2 --endpoint-url https://rds-ap-southeast-2.amazon.com for running DB resources

Region: us-west-2 --endpoint-url https://rds-ap-southeast-2.amazon.com, contains following running DB resources:
------------------------------------------------------------
mssysm-gldnd-14-taz-repl-enabled-1-instance-1   db.r6gd.4xlarge available

```

### Getting Help

```
$ ./manage_db_resources.sh --help

This is a helper bash script to help manage RDS and Aurora DB instances and cluster for a region

Supported Regions:    ap-southeast-2, mammoth, EC2 prod regions us-east-2, eu-west-1, etc
Supported engines:    postgres and aurora-postgresql

Definitions:
              EC2_REGION prod region is the physical AWS region(s)
              RDS_REGION for test regions requires some manual setup since while they are physically located in an AWS region they are accessible via a custom API endpoint-url

Supported arguments are:
   --create        Prompts user for variables to create a DB instance or cluster
   --delete        Prompts user for DB or cluster identifiers for cleanup
   --list          Prompts user for region and lists running DB resournces
   --frugal        Check PROD regions and RDS Dev regions ap-southeast-2 and mammoth for running resources
   --stop          Prompts user for region and stops running DB resournces
   --start         Prompts user for region and starts running DB resournces
   --create-ec2    Prompts user for variables to create a EC2 client instance in the same VPC, subnet and security group as the DB instance specified
   --help          Prints this information

Examples:
  ./manage_db_resources --list
  ./manage_db_resources --create
  ./manage_db_resources --delete
  ./manage_db_resources --frugal
  ./manage_db_resources --stop
  ./manage_db_resources --start
  ./manage_db_resources --create-ec2


```



## Contributing

Suggestions or improvements welcome.

## License
