#!/bin/bash

 ############################################################################################
 #                                                                                          #
 # Description: Supports creating and managing DB instances SAZ/MAZ and clusters TAZ/Aurora #
 #  - Supports creating ec2 clients running a specified AMI or AL2                          #
 #  - ec2_clients created via this script are launched in the same VPC, subnet and          #
 #  - security group(s) as the specified DB instance to support low network latency & access#
 #  - Supports listing running resources for the region, stop, start, reboot and deletes    #
 #                                                                                          #
 # Name:    manage_db_resources.sh                                                          #
 # Created: JUN 2023                                                                        #
 # Author:  Sean@                                                                         #
 # Version: 1.0                                                                             #
 #                                                                                          #
 # Notes:                                                                                   #
 # This script depends on the AWS CLI being installed and in your path, your credentials    #
 # need to be setup correctly. There is very limited error handling and therefore the       #
 # user input needs to be valid, some defaults are configured but they may not be valid     #
 # for your account or region.                                                              #
 #                                                                                          #
 # See the print_help() function for some onboarding help and supported options             #
 #                                                                                          #
 # ./manage_db_resources.sh --help                                                          #
 #                                                                                          #
 ############################################################################################

# DEFAULTS_SECTION
# Useful defaults which you can customize for your requirements.
DEFAULT_AWSREGION="ap-southeast-2"            # Default region to use, defined in the select_region function
DEFAULT_DBCLASS="db.t3.micro"           # Default DB instance class to use
DEFAULT_ENGINE="postgres"               # Default DB engine to use
# Programmatically select the latest version of the engine for the PROD region in my case us-west-2
DEFAULT_VERSION=$(aws rds describe-db-engine-versions --region us-west-2 --engine $DEFAULT_ENGINE --query 'DBEngineVersions[].[EngineVersion]' --output text | tail -n1)
DEFAULT_DBSTORAGETYPE="gp3"             # Default DB storage type to use
DEFAULT_DBSTORAGESIZE=20                # Default DB storage size in GiB to use
DEFAULT_DBSUBNETGRP="ap-southeast-2-default"  # Default DB subnet group to use, you can find your existing groups using the --list-subnet-groups option
NUM_INSTANCES=1                         # Number of DB instances/clusters to create
DEFAULT_PERSIST="n"                     # Default to not retain instance(s)/cluster(s) 7 days to auto-delete in preprod
DEFAULT_PERSIST_DAYS=30                 # Number of days to retain instance(s)/cluster(s) before auto-delete in preprod regions
#DEFAULT_AZ="--availability-zone us-west-2a"	# Default availability zone, use this rarely only when you need to ensure a specific AZ is used


# Less useful defaults which you can customize for your requirements
DEFAULT_CUST_PG="n"                     # Default to not use a custom parameter group
DEFAULT_EMPI="y"                        # Default to not enable Enhanced Monitoring
DEFAULT_HA_ENABLED="n"                  # Default to not enable Multi-AZ
DEFAULT_HA="maz"                        # Default to create a Multi-AZ DB instance, options are maz or taz
DEFAULT_LOGVOL="n"                      # Default to not use dedicated log volume
# END DEFAULTS_SECTION

# Function to list available versions in the region
function list_db_versions() {
    read -p "Enter the DB engine (default $DEFAULT_ENGINE): " DB_ENGINE
    DB_ENGINE=${DB_ENGINE:-$DEFAULT_ENGINE}
        if [[ $DB_ENGINE == "aurora"* ]]; then
		    echo "Listing Aurora $DB_ENGINE Versions for region: $RDS_REGION"
		    aws rds describe-db-engine-versions --engine $DB_ENGINE \
			    --query 'DBEngineVersions[].[EngineVersion, Engine]' $RDS_REGION --output table
	    else
		    echo "Listing $DB_ENGINE Versions for region: $RDS_REGION"
		    aws rds describe-db-engine-versions --engine $DB_ENGINE \
			    --query 'DBEngineVersions[].[EngineVersion, Engine]' $RDS_REGION --output table
        fi
}

# Function to list available upgrade paths in the region
function list_db_upgrade_paths() {
    read -p "Enter the DB engine (default $DEFAULT_ENGINE): " DB_ENGINE
    DB_ENGINE=${DB_ENGINE:-$DEFAULT_ENGINE}
    read -p "Enter the current DB version (default $DEFAULT_VERSION): " DB_VERSION
    DB_VERSION=${DB_VERSION:-$DEFAULT_VERSION}
    echo "Listing Supported upgrade paths in region: $RDS_REGION for $DB_ENGINE and $DB_VERSION"
    aws rds describe-db-engine-versions \
        --engine $DB_ENGINE \
        --engine-version $DB_VERSION \
        --query "DBEngineVersions[*].ValidUpgradeTarget[*].{EngineVersion:EngineVersion}" --include-all --output table $RDS_REGION
}

# Create function to display db-subnet-groups
function list_db_subnet_groups() {
    echo "Listing available DB subnet groups in the region: $RDS_REGION"
    aws rds describe-db-subnet-groups --query 'DBSubnetGroups[].[DBSubnetGroupName,VpcId]' $RDS_REGION --output table
}

# Create function to display db-parameter-groups or db-cluster-parameter-groups
function list_db_param_groups() {
    read -p "DB instance or DB cluster parameter groups? (default instance): " PARAM_GROUP_TYPE
    PARAM_GROUP_TYPE=${PARAM_GROUP_TYPE:-instance}
    case "$PARAM_GROUP_TYPE" in
        instance)
            echo "Listing available DB parameter groups in the region: $RDS_REGION"
            aws rds describe-db-parameter-groups \
            --query 'DBParameterGroups[].[DBParameterGroupName, DBParameterGroupFamily, Description]' \
            $RDS_REGION --output table
        ;;
        cluster)
            echo "Listing available DB cluster parameter groups in the region: $RDS_REGION"
            aws rds describe-db-cluster-parameter-groups \
            --query 'DBClusterParameterGroups[].[DBClusterParameterGroupName, DBParameterGroupFamily, Description]' \
            $RDS_REGION --output table
        ;;
        *)
            echo "ERROR: Valid entries are instance or cluster, exiting"
            exit 1
    esac
}

# Create function to support rebooting DB instances
function reboot_db_resources() {
    read -p "Enter the DB instance identifier(s) separated by space: " -a DB_INSTANCE_LIST
    for dbinstance in $DB_INSTANCE_LIST
    do
        aws rds reboot-db-instance --db-instance-identifier $dbinstance $RDS_REGION > /dev/null
    done
}
# Configure the region to use, if you wanted to add other non-prod RDS regions add the correct details below
# If you add a new pre-prod region below you will need to add it to the dev_regions array in the get_frugal function
function select_region() {
    read -p "Which RDS region (default $DEFAULT_AWSREGION) ? " AWSREGION
	    AWSREGION=${AWSREGION:-$DEFAULT_AWSREGION} 
    case "$AWSREGION" in
        preview)
            RDS_REGION="--region us-east-2 --endpoint-url https://rds-preview.us-east-2.amazonaws.com"
            export EC2_REGION=$(echo $RDS_REGION | awk -F" " '{print $1 " " $2}')
        ;;
        *)
            RDS_REGION="--region $AWSREGION"
            export EC2_REGION=$RDS_REGION
            ;;
    esac
      
}

# Called when creating an Aurora cluster
function create_aurora_cluster() {
        # We first need to create the cluster
    	aws rds create-db-cluster --db-cluster-identifier $CLUSTER_ID \
			--db-subnet-group-name $DBSUBNETGRP --vpc-security-group-ids $VPC_SEC_GROUPS \
			--engine $ENGINE --engine-version $VERSION \
			--master-username $MASTER_USER --master-user-password $MASTER_PASSWORD --port $DBPORT  \
            $SERVERLESS_CLUSTER \
            $CUSTOM_PARAM_GROUP \
            $PERSIST_DAYS_TAG \
            $RDS_REGION | tee -a $LOGFILE
		sleep 5
        # After the cluster is created we can create a DB instance associated with the cluster
		aws rds create-db-instance --db-instance-identifier $INSTANCE_ID \
			--db-cluster-identifier $CLUSTER_ID \
			--engine $ENGINE --engine-version $VERSION \
			--db-instance-class $DBCLASS \
			--publicly-accessible --no-auto-minor-version-upgrade \
            $PERSIST_DAYS_TAG \
	    $DEFAULT_AZ \
            $EMPISTR $RDS_REGION | tee -a $LOGFILE
}

 # Called for a traditional SAZ/MAZ DB instance
function create_rds_instance() {
    if [[ $DBSTORAGETYPE == io* ]] || [[ $DBSTORAGETYPE == "gp3" ]]; then
        aws rds create-db-instance --db-instance-identifier $INSTANCE_ID --db-instance-class $DBCLASS \
        --engine $ENGINE --engine-version $VERSION \
        --db-subnet-group-name $DBSUBNETGRP --vpc-security-group-ids $VPC_SEC_GROUPS \
        --allocated-storage $DBSTORAGESIZE --storage-type $DBSTORAGETYPE \
        $MAX_IOPS \
        $GP3_THROUGHPUT \
        --master-username $MASTER_USER --master-user-password $MASTER_PASSWORD --port $DBPORT \
        --publicly-accessible --no-auto-minor-version-upgrade \
        $MULTI_AZ \
        $DLV_ENABLED \
        $EMPISTR \
        $CUSTOM_PARAM_GROUP \
        $PERSIST_DAYS_TAG \
	$DEFAULT_AZ \
        $RDS_REGION | tee -a $LOGFILE
    else
        aws rds create-db-instance --db-instance-identifier $INSTANCE_ID --db-instance-class $DBCLASS \
        --engine $ENGINE --engine-version $VERSION \
        --db-subnet-group-name $DBSUBNETGRP --vpc-security-group-ids $VPC_SEC_GROUPS \
        --allocated-storage $DBSTORAGESIZE --storage-type $DBSTORAGETYPE \
        --master-username $MASTER_USER --master-user-password $MASTER_PASSWORD --port $DBPORT \
        --publicly-accessible --no-auto-minor-version-upgrade \
        $MULTI_AZ $EMPISTR \
        $CUSTOM_PARAM_GROUP \
        $PERSIST_DAYS_TAG \
        $RDS_REGION | tee -a $LOGFILE
    fi
}

 # Called to create a TAZ MultiAZ DB Cluster
function create_taz_instance() {
    if [[ $DBSTORAGETYPE == io* ]]; then
        aws rds create-db-cluster --db-cluster-identifier $INSTANCE_ID --db-cluster-instance-class $DBCLASS \
        --engine $ENGINE --engine-version $VERSION \
        --db-subnet-group-name $DBSUBNETGRP --vpc-security-group-ids $VPC_SEC_GROUPS \
        --allocated-storage $DBSTORAGESIZE --storage-type $DBSTORAGETYPE \
        $MAX_IOPS \
        --master-username $MASTER_USER --master-user-password $MASTER_PASSWORD --port $DBPORT \
        --publicly-accessible --no-auto-minor-version-upgrade \
        $MULTI_AZ $EMPISTR \
        $CUSTOM_PARAM_GROUP \
        $PERSIST_DAYS_TAG \
        $RDS_REGION | tee -a $LOGFILE
    else
        aws rds create-db-cluster --db-cluster-identifier $INSTANCE_ID --db-cluster-instance-class $DBCLASS \
        --engine $ENGINE --engine-version $VERSION \
        --db-subnet-group-name $DBSUBNETGRP --vpc-security-group-ids $VPC_SEC_GROUPS \
        --allocated-storage $DBSTORAGESIZE --storage-type $DBSTORAGETYPE \
        --master-username $MASTER_USER --master-user-password $MASTER_PASSWORD --port $DBPORT \
        --publicly-accessible --no-auto-minor-version-upgrade \
        $MULTI_AZ $EMPISTR \
        $CUSTOM_PARAM_GROUP \
        $PERSIST_DAYS_TAG \
        $RDS_REGION | tee -a $LOGFILE
    fi
}

 # This just reports what's running in the region you specified, can be useful when you wish to monitor when the creates are done
function describe_db_resources () {
    # Adding child functions, not generally great but should be ok here.
    function list_instances() {
        echo
		echo "########################################################################"
		echo "#                                                                      #"
		echo "#       		Listing DB instances                                 "
        echo "#                                                                      #"
        echo "#  			  CTRL + C to Exit                                   "
		echo "#                                                                      #"
		echo "########################################################################"
        echo RDS_REGION: $RDS_REGION                                                     
        echo 
       
		aws rds describe-db-instances \
        --query 'DBInstances[].[DBInstanceIdentifier,DBInstanceStatus,DBInstanceClass,EngineVersion,AvailabilityZone,Endpoint.Address]' \
        $RDS_REGION  --output table 
    }

    function list_clusters() {
		echo
		echo "###########################################################################"
		echo "#                                                                      	#"
		echo "#       		Listing DB Clusters                                  	#"
		echo "# Output:									#" 
		echo "# DBClusterId, Engine Version, Status, Writer DBInstanceID    		#"
		echo "# and DBCluster Endpoint 							#"
        echo "#                                                                      	#"
		echo "#  			 CTRL + C to Exit                              	#"
        echo "#                                                                  	#"
		echo "###########################################################################"
        echo RDS_REGION: $RDS_REGION                                                     
        echo

		aws rds describe-db-clusters \
	--query 'DBClusters[].[DBClusterIdentifier,EngineVersion,Status,DBClusterMembers[? IsClusterWriter == `true` ].DBInstanceIdentifier,Endpoint]' \
        $RDS_REGION --output json
	}

    echo
	read -p "List existing DB instances, clusters or default: both: " LIST_RESOURCE
        LIST_RESOURCE=${LIST_RESOURCE:-both}
    case  $LIST_RESOURCE in
        both)
            while [ 1 ]; do
                clear
                list_instances
                list_clusters
                sleep 30
            done
        ;;
        instances)
            while [ 1 ]; do
                clear
                list_instances
                sleep 30
            done
        ;;
        clusters)
            while [ 1 ]; do
                clear
                list_clusters
                sleep 30
            done
    esac
}

 # This is detructive and no final snapshot is completed so be careful calling this
function delete_db_resources() {
    read -p "Deleting clusters or instances? (default instance, cluster) " DELETE_RESOURCE
    DELETE_RESOURCE=${DELETE_RESOURCE:-instance}
    if [[ $DELETE_RESOURCE == "cluster" ]] || [[ $DELETE_RESOURCE == "instance" ]]; then
        read -p "Enter DB instance or cluster identifier(s): " DELETE_RESOURCE_LIST
        else
        echo "ERROR: Valid options are instance or cluster, exiting"
        exit 1
    fi

    echo "☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ "
    echo "☠                                                                                                     ☠"
    echo "☠                         WARNING WARNING WARNING - This is DESCTRUCTIVE                              ☠"
    echo "☠                                                                                                     ☠"
    echo "☠        WARNING: The following list of DB resources are going to be deleted with no backup           ☠"
    echo "☠        IMPACTED REGION IS: $RDS_REGION                                                              ☠"
    echo "☠                                                                                                     ☠"
    echo "☠         Instances marked for death:                                                                 ☠"
    echo            $DELETE_RESOURCE_LIST | sed 's/ /\n/g'                                                       
    echo "☠                                                                                                     ☠"
    echo "☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ ☠ "
    echo
    read -p "Are you sure you wish to continue and permanently delete these resources? " DELETE_CONFIRM
    DELETE_CONFIRM=${DELETE_CONFIRM:-n}
    if [[ $DELETE_CONFIRM =~ ^[Yy]$ ]]; then
    case $DELETE_RESOURCE in
        instance)
            for dbinstance in $DELETE_RESOURCE_LIST
                do
                aws rds delete-db-instance --db-instance-identifier $dbinstance --skip-final-snapshot $RDS_REGION> /dev/null
            done
            sleep 10
            echo "INFO: Deletion complete"
        ;;
        cluster)
            for dbcluster in $DELETE_RESOURCE_LIST
                do
                aws rds delete-db-cluster --db-cluster-identifier $dbcluster --skip-final-snapshot $RDS_REGION > /dev/null
            done
            sleep 10
            echo "INFO: Deletion complete"
    esac
    else
        echo "INFO: Exiting per user request, nothing deleted"
        exit 0
    fi
}

function get_frugal() {
    echo "Checking Production regions for running resources"
    echo ===================================================
    for region in $(aws ec2 describe-regions --query 'Regions[].[RegionName]' --region us-west-2 --output text | sort);
    do
        echo "Checking region: $region for running DB and EC2 resources"
        db_instances=$(aws rds describe-db-instances --query 'DBInstances[].[DBInstanceIdentifier,DBInstanceClass,DBInstanceStatus,InstanceCreateTime]' --region $region --output text | sort -k 2)
        if [[ -n $db_instances ]]; then
            echo
            echo "Region: $region, contains following running DB resources:"
            echo ------------------------------------------------------------
            echo "$db_instances"
        fi

        db_clusters=$(aws rds describe-db-clusters --query 'DBClusters[].[DBClusterIdentifier,DBClusterInstanceClass,Engine,Status,ClusterCreateTime]' --region $region --output text | sort -k 3)
        if [[ -n $db_clusters ]]; then
            echo
            echo "Region: $region, contains following running DB Clusters:"
            echo ------------------------------------------------------------
            echo "$db_clusters"
        fi

        ec2_instances=$(aws ec2 describe-instances --output text --query 'Reservations[].Instances[? State.Name == `running`].[Tags[?Key==`Name`]|[0].Value,InstanceId,InstanceType,State.Name,Placement.AvailabilityZone,LaunchTime,PublicIpAddress]' --region $region --output text | sort -k 2)
        if [[ -n $ec2_instances ]]; then
            echo
            echo "Region: $region, contains following running EC2 resources:"
            echo ------------------------------------------------------------
            echo "$ec2_instances"
        fi
        echo
    done

    echo "Checking Development and QA regions for running resources"
    echo ===================================================
    for dev_region in "us-east-2 --endpoint-url https://rds-preview.us-east-2.amazonaws.com";
    do
        echo "Checking region: $dev_region for running DB resources"
                db_instances=$(aws rds describe-db-instances --query 'DBInstances[].[DBInstanceIdentifier,DBInstanceClass,DBInstanceStatus]' --region $dev_region --output text | sort -k 2)
        if [[ -n $db_instances ]]; then
            echo
            echo "Region: $dev_region, contains following running DB resources:"
            echo ------------------------------------------------------------
            echo "$db_instances"
        fi

        db_clusters=$(aws rds describe-db-clusters --query 'DBClusters[].[DBClusterIdentifier,DBClusterInstanceClass,Engine,Status]' --region $dev_region --output text | sort -k 3)
        if [[ -n $db_clusters ]]; then
            echo
            echo "Region: $dev_region, contains following running DB Clusters:"
            echo ------------------------------------------------------------
            echo "$db_clusters"
        fi
    done
    echo
}

 # Grab the security group ID's for the given DB Subnet group
function get_vpc_and_sg() {
  # Get the DB subnet group name as a parameter
  DB_SUBNET_GROUP_NAME=$1
  # EC2_REGION=$2

  # Use AWS CLI to get the VPC ID associated with the DB subnet group
  VPC_ID=$(aws rds describe-db-subnet-groups --db-subnet-group-name $DB_SUBNET_GROUP_NAME --query 'DBSubnetGroups[].VpcId' $RDS_REGION --output text)

  # If the VPC_ID is empty or null, exit the function
  if [ -z "$VPC_ID" ]; then
    echo "ERROR: No VPC found for the given DB subnet group, check the group name exists in the selected region, exiting."
    exit 1
  fi

  # Use AWS CLI to get the IDs of security groups associated with the VPC
  # VPC_SEC_GROUPS=$(aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC_ID --query 'SecurityGroups[].GroupId' --region $EC2_REGION --output text)
  VPC_SEC_GROUPS=$(aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC_ID --query 'SecurityGroups[].GroupId' $EC2_REGION --output text)

  # If the VPC_SEC_GROUPS is empty or null, exit the function
  if [ -z "$VPC_SEC_GROUPS" ]; then
    echo "ERROR: No Security Groups found for the VPC associated with the given DB subnet group, exiting."
    exit 1
  fi

 # ENI's have a limit of 5 attached security groups per ENI therefore check if we returned more than 5 security groups
 # Ref: https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html#vpc-limits-security-groups
  # Return the IDs of security groups as a space-separated list
  VPC_SEC_GROUPS_COUNT=$(echo $VPC_SEC_GROUPS | wc -w)
  if [[ $VPC_SEC_GROUPS_COUNT -gt 5 ]]; then
    echo "ERROR: Your VPC: $VPC_ID in region: $EC2_REGION has more than 5 security groups associated with it, reduce the number or pick a different DB subnet group, exiting"
    echo "CONTEXT: https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html#vpc-limits-security-groups"
    exit 1
  fi
}

 # Gathers the network related informatiion for the DB resource so that the client can be created in the same VPC, subnet and security group
function get_db_eni_info() {
    DB_IDENTIFIER=$1
    #TARGET_TYPE=$2
    # This is required to correctly find the IP address of the writer for a cluster vs an instance for SAZ/MAZ
    # read -p "Are you targetting a Aurora or TAZ cluster identifier? (y / default: n): " TARGET_TYPE
    #     TARGET_TYPE=${TARGET_TYPE:-n}
        if [[ $TARGET_TYPE =~ ^[Yy]$ ]]; then
            ENDPOINT_URL=$(aws rds describe-db-clusters --db-cluster-identifier $DB_IDENTIFIER --query 'DBClusters[].[Endpoint]' --output text $RDS_REGION)
        else
            ENDPOINT_URL=$(aws rds describe-db-instances --db-instance-identifier $DB_IDENTIFIER --query 'DBInstances[].[Endpoint.Address]' --output text $RDS_REGION)
        fi

    IPV4_ADDRESS=$(dig +short $ENDPOINT_URL | grep -v amazon)
    NETWORK_INTERFACE=$(aws ec2 describe-network-interfaces --filters Name=addresses.association.public-ip,Values=$IPV4_ADDRESS --query 'NetworkInterfaces[?Description==`RDSNetworkInterface` && Status==`in-use`].[NetworkInterfaceId,VpcId,SubnetId,Groups[0].GroupId]' --region $CLIENT_REGION --output text)
    read -r ENI_ID VPC_ID SUBNET_ID SG_ID <<< "$NETWORK_INTERFACE"
    echo $DB_IDENTIFIER $VPC_ID $SUBNET_ID $SG_ID
    #echo $DB_IDENTIFIER $IPV4_ADDRESS $ENI_ID $VPC_ID $SUBNET_ID $SG_ID
}

 # Creates the EC2 client and tags it with the DB instance identifier
function create_ec2_instance() {
    #echo "This is the CREATE FUNCTION $DB_IDENTIFIER $IPV4_ADDRESS $ENI_ID $VPC_ID $SUBNET_ID $SG_ID"
    DB_IDENTIFIER=$1
    VPC_ID=$2
    SUBNET_ID=$3
    SG_ID=$4

    read -p "Client: EC2 Type: $EC2_CLASS AMI: $AMI_ID will be launched into Subnet: $SUBNET_ID, Security Group: $SG_ID, for DB resource: $DB_IDENTIFIER, continue? (y, default: n) " LAUNCH_CLIENT
    if [[ $LAUNCH_CLIENT =~ ^[Yy]$ ]]; then
        INSTANCE_ID=$(aws ec2 run-instances --image-id $AMI_ID --count 1 --instance-type $EC2_CLASS --key-name $KEYPAIR_NAME --subnet-id $SUBNET_ID --security-group-ids $SG_ID --associate-public-ip-address --query 'Instances[0].InstanceId' --output text --region $CLIENT_REGION)
        # Wait for the instance to move to the running state
        echo "Launching client instance for DB resource: $DB_IDENTIFIER, please wait..."
        aws ec2 wait instance-running --instance-ids $INSTANCE_ID

        # Tag the instance with Name=client-$DBInstanceIdentifier
        aws ec2 create-tags --resources $INSTANCE_ID --tags Key=Name,Value=client-$DB_IDENTIFIER
        echo $INSTANCE_ID
        else
            echo "INFO: Cancelling client launch per user request, exiting."
            exit 0
    fi
}

 # The main client creation function that calls the above functions
function create_client_for_db_resource() {
read -p "Enter the DB instance identifiers separated by space: " -a DB_LIST
read -p "Enter the AWS PROD region name where you want the client launched: " CLIENT_REGION
read -p "Enter the EC2 instance type for the client: " EC2_CLASS

# This allows us to pull the latest Amazon Linux 2 AMI for the region if the user doesn't specify an AMI_ID
read -p "Specify the ID of the AMI you wish to use, if none script will launch using the latest Amazon Linux 2 AMI for the region: " USER_AMI_ID
    USER_AMI_ID=${USER_AMI_ID:-none}
    if [[ $USER_AMI_ID == "none" ]]; then
        read -p "Select architecture (arm64 or x86_64): " EC2_ARCH
            case $EC2_ARCH in
                arm64)
                    AMI_ID=$(aws ec2 describe-images --owners amazon --query 'sort_by(Images[?starts_with(Name, `amzn2-ami-kernel`) && Architecture == `arm64` && Name != `null`], &CreationDate)[*].[ImageId] | reverse(@) | [0:1]' --region $CLIENT_REGION --output text)
                ;;
                x86_64)
                    AMI_ID=$(aws ec2 describe-images --owners amazon --query 'sort_by(Images[?starts_with(Name, `amzn2-ami-kernel`) && Architecture == `x86_64` && Name != `null`], &CreationDate)[*].[ImageId] | reverse(@) | [0:1]' --region $CLIENT_REGION --output text)
                ;;
            esac
        echo "INFO: Found AMI: $AMI_ID for architecture: $EC2_ARCH"
        else
            AMI_ID=$USER_AMI_ID
    fi

read -p "Enter the name of the keypair that you wish to use: " KEYPAIR_NAME 

declare -a INSTANCE_INFO

# This is required to correctly find the IP address of the writer for a cluster vs an instance for SAZ/MAZ
read -p "Are you targetting a Aurora or TAZ cluster identifier? (y / default: n): " TARGET_TYPE
TARGET_TYPE=${TARGET_TYPE:-n}

    # Loop over each DB and store the gathered info in our array.
    for DB in "${DB_LIST[@]}"; do
        INFO=$(get_db_eni_info $DB)
        #read -r DB_IDENTIFIER IPV4_ADDRESS ENI_ID VPC_ID SUBNET_ID SG_ID <<< "$INFO"
        read -r DB_IDENTIFIER VPC_ID SUBNET_ID SG_ID <<< "$INFO"
        INSTANCE_INFO+=("Creating EC2 instance for $DB_IDENTIFIER... EC2 Type: $EC2_CLASS AMI: $AMI_ID will be launched into Subnet: $SUBNET_ID, Security Group: $SG_ID")
        echo 
        echo "INFO: Creating EC2 instance for $DB_IDENTIFIER..."
        INSTANCE_ID=$(create_ec2_instance $DB_IDENTIFIER $VPC_ID $SUBNET_ID $SG_ID)
        #echo "EC2 instance $INSTANCE_ID created for $DB_IDENTIFIER"
    done
}

# Provides some help
function print_help() {
    echo
    echo "This is a helper bash script to help manage RDS and Aurora DB instance(s) and cluster(s) for a region"
    echo "This can be useful in pre-prod regions where the AWS Console may not be available"
    echo "Or to create and manage multiple test resources quickly and with the same configuration"
    echo
    echo "Supported Regions:    preview, EC2 "prod" regions us-east-2, eu-west-1, etc"
    echo "Supported engines:    postgres, aurora-postgresql, mysql, mariadb, aurora, aurora-mysql"
    echo "Supported classes:    Intel, Graviton and Serverless v2"
    echo 
    echo "Definitions: "
    echo "              EC2_REGION "prod" region is the physical AWS region(s)"
    echo "              RDS_REGION for test regions requires some manual setup since while they are physically located in an AWS region they are accessible via a custom API endpoint-url"
    echo ""
    echo "Onboarding: "
    echo " 1. Ensure you have the AWS CLI installed and configured with your credentials"
    echo " 2. Running the script for the first time will try to help you create the $HOME/.manage_db_resources_secrets.sh file"
    echo " 3. Edit the $HOME/.manage_db_resources_secrets.sh file with your account details"
    echo " 4. Review the "DEFAULTS_SECTION" variables set at the top of the script"
    echo ""
    echo "Supported arguments are: "
    echo "   --create               Prompts user for variables to create a DB instance or cluster"
    echo "   --delete               DESTRUCTIVE: Prompts user for DB or cluster identifiers to delete"
    echo "   --list                 Prompts user for region and lists running DB resournces"
    echo "   --list-versions        Lists available DB engine versions"
    echo "   --list-upgrade-paths   Lists available DB engine upgrade paths"
    echo "   --list-param-groups    Lists available DB parameter groups"
    echo "   --list-subnet-groups   Lists available DB subnet groups"
    echo "   --frugal               Check PROD regions and RDS pre-prod regions for running resources"
    echo "   --stop                 Prompts user for region and stops running DB resournces"
    echo "   --start                Prompts user for region and starts running DB resournces"
    echo "   --reboot               Prompts user for DB instance identifier(s) to reboot"
    echo "   --create-ec2           Prompts user for variables to create a EC2 client instance in the same VPC, subnet and security group as the DB instance specified"
    echo "   --help                 Prints this information"
    echo
    echo "Examples: "
    echo "  ./manage_db_resources --list"
    echo "  ./manage_db_resources --create"
    echo "  ./manage_db_resources --delete"
    echo "  ./manage_db_resources --frugal"
    echo "  ./manage_db_resources --stop"
    echo "  ./manage_db_resources --start"
    echo "  ./manage_db_resources --reboot"
    echo "  ./manage_db_resources --create-ec2"
    echo "  ./manage_db_resources --list-versions"
    echo "  ./manage_db_resources --list-upgrade-paths"
    echo "  ./manage_db_resources --list-param-groups"
    echo "  ./manage_db_resources --list-subnet-groups"
    echo
}

# This function may be called if the user has not onboarded the script yet
help_onboarding() {
    # We likely reached here as this is the first time the user ran the script so let's check for:
    # 1. AWS CLI installed and in the path
    # 2. AWS CLI credentials are setup correctly
    # 3. Create a template secrets file for the user to edit from the HEREDOC below
    # Check that the user has the AWS CLI installed and in their path
    echo "INFO: Validating that the aws command-line is installed and available in your path..."
    if ! command -v aws &> /dev/null; then
        echo "ERROR: The AWS CLI is required to run this script, please install it and configure your credentials, exiting."
        echo ""
        exit 1
    else
        echo "INFO: The AWS CLI is installed and available in your path."
        echo ""
    fi

    # Check that the AWS credentials exist by trying to access an RDS API in the account
    echo ""
    echo "Validating that the AWS CLI credentials are setup correctly..."
    select_region
    if ! aws rds describe-db-instances $RDS_REGION > /dev/null
    then
        echo "ERROR: AWS CLI credentials are not setup correctly, please configure them and try again, exiting."
        echo "HINT: https://docs.aws.amazon.com/cli/v1/userguide/cli-configure-files.html"
        exit 1
    else
        echo ""
        echo "INFO: AWS CLI credentials are setup correctly."
        echo ""
    fi

    # Prompt the user to create the secrets file if it does not already exist with the correct variables
    echo "INFO: Validating that the $HOME/.manage_db_resources_secrets.sh file exists..."
    if [[ ! -f $HOME/.manage_db_resources_secrets.sh ]]; then
        echo "ERROR: The $HOME/.manage_db_resources_secrets.sh file does not exist, please create it with the correct variables, exiting."
        read -p "Would you like to create the $HOME/.manage_db_resources_secrets.sh file now? (y/n) " CREATE_SECRETS
        if [[ $CREATE_SECRETS =~ ^[Yy]$ ]]; then
            echo ""
            echo "Creating $HOME/.manage_db_resources_secrets.sh file..."
# DO NOT CHANGE THE BELOW HEREDOC
            cat <<EOF > $HOME/.manage_db_resources_secrets.sh
#!/bin/sh
# Set the following environment variables to match your environment and needs
export MASTER_USER=$(whoami)
export MASTER_PASSWORD=SomePassword
export DBPORT=5432
export AWS_ACCOUNT_ID=1234567890            # your AWS account ID
export EM_ROLE=rds-monitoring-role          # this should not need to change.
# PI Keys are per region so this is a bit messy, if you add regions here there is a case statement below which needs updating
export USW2_PI_KEY="abc123-def456-ghi789"   # your AWS PI key for the US West 2 region
export USE1_PI_KEY="zaq321-wsx654-edc987"   # your AWS PI key for the US East 1 region
export USE2_PI_KEY=""
export EUW1_PI_KEY=""
export EUW2_PI_KEY=""
export APSE1_PI_KEY=""
export APSE2_PI_KEY=""
EOF
# DO NOT CHANGE THE ABOVE HEREDOC
            chmod 700 $HOME/.manage_db_resources_secrets.sh
            echo "INFO: $HOME/.manage_db_resources_secrets.sh file created, please edit it with your details and re-run the script, exiting."
            echo ""
        else 
            echo "INFO: Exiting per user request, nothing created."
            echo ""
            exit 1
        fi
    else
        echo ""
        echo "INFO: The $HOME/.manage_db_resources_secrets.sh file exists."
        echo "HINT: Make sure to edit the file with your details before running the script."
        exit 0
    fi

}

# Supports stopping clusters and instances
function stop_db_resources() {
    read -p "Stopping clusters or instances? (default instance, cluster) " STOP_RESOURCE
    STOP_RESOURCE=${STOP_RESOURCE:-instance}
    if [[ $STOP_RESOURCE == "instance" ]] || [[ $STOP_RESOURCE == "cluster" ]]; then
           read -p "Enter DB instance or cluster identifier(s): " STOP_RESOURCE_LIST
        else
        echo "ERROR: Valid options are instance or cluster, exiting"
        exit 1
    fi

    echo "#######################################################################################################"
    echo "#                                                                                                     #"
    echo "#                         STOPPING DB RESOURCES                                                       #"
    echo
    echo "IMPACTED REGION IS: $RDS_REGION"
    echo 
    echo "Instances to be STOPPED:"
    echo $STOP_RESOURCE_LIST | sed 's/ /\n/g'
    echo
    echo "#######################################################################################################"
    echo
    read -p "Are you sure you wish to continue and STOP these resources? " STOP_CONFIRM
    
    if [[ $STOP_CONFIRM =~ ^[Yy]$ ]]; then
    case $STOP_RESOURCE in
        instance)
            for dbinstance in $STOP_RESOURCE_LIST
                do
                aws rds stop-db-instance --db-instance-identifier $dbinstance $RDS_REGION> /dev/null
            done
            sleep 10
            echo "INFO: Stopping complete"
        ;;
        cluster)
            for dbcluster in $STOP_RESOURCE_LIST
                do
                aws rds stop-db-cluster --db-cluster-identifier $dbcluster $RDS_REGION > /dev/null
            done
            sleep 10
            echo "INFO: Stopping complete"
    esac
    else
        echo "INFO: Exiting per user request, nothing changed"
        exit 0
    fi
}

# Supports starting clusters and instances
function start_db_resources() {
    read -p "Starting clusters or instances? (default instance, cluster) " START_RESOURCE
    START_RESOURCE=${START_RESOURCE:-instance}
    if [[ $START_RESOURCE == "instance" ]] || [[ $START_RESOURCE == "cluster" ]]; then
        read -p "Enter DB instance or cluster identifier(s): " START_RESOURCE_LIST
        else
        echo "ERROR: Valid options are instance or cluster, exiting"
        exit 1
    fi
   
    echo "#######################################################################################################"
    echo "#                                                                                                     #"
    echo "#                         STARTING DB RESOURCES                                                       #"
    echo
    echo "IMPACTED REGION IS: $RDS_REGION"
    echo 
    echo "Instances to be STARTED:"
    echo $START_RESOURCE_LIST | sed 's/ /\n/g'
    echo
    echo "#######################################################################################################"
    echo
    read -p "Are you sure you wish to continue and START these resources? " START_CONFIRM
    
    if [[ $START_CONFIRM =~ ^[Yy]$ ]]; then
    case $START_RESOURCE in
        instance)
            for dbinstance in $START_RESOURCE_LIST
                do
                aws rds start-db-instance --db-instance-identifier $dbinstance $RDS_REGION> /dev/null
            done
            sleep 10
            echo "INFO: Starting complete"
        ;;
        cluster)
            for dbcluster in $START_RESOURCE_LIST
                do
                aws rds start-db-cluster --db-cluster-identifier $dbcluster $RDS_REGION > /dev/null
            done
            sleep 10
            echo "INFO: Starting complete"
    esac
    else
        echo "INFO: Exiting per user request, nothing changed"
        exit 0
    fi
}

# Main function
function main () {
    set -e

    # The settings below should not need to be customized
    export USTR=`cat /dev/urandom | tr -dc '[:alpha:]' | fold -w 5 | head -n 1`

    read -p "DB instance type (default $DEFAULT_DBCLASS, db.r6i.16xlarge, db.serverless) : " DBCLASS
	DBCLASS=${DBCLASS:-$DEFAULT_DBCLASS} 

    read -p "DB engine (default $DEFAULT_ENGINE): " ENGINE
	ENGINE=${ENGINE:-$DEFAULT_ENGINE}
    if [[ $DBCLASS == "db.serverless" ]] && [[ $ENGINE != "aurora"* ]]; then
        echo "ERROR: Serverless is only supported for Aurora, exiting."
        exit 1
        else
        SERVERLESS_CLUSTER="--serverless-v2-scaling-configuration MinCapacity=1,MaxCapacity=4"
    fi

    read -p "DB engine version (default $DEFAULT_VERSION): " VERSION
        VERSION=${VERSION:-$DEFAULT_VERSION}

    read -p "Enter DB Subnet Group to use (default: $DEFAULT_DBSUBNETGRP): " DBSUBNETGRP
    	DBSUBNETGRP=${DBSUBNETGRP:-$DEFAULT_DBSUBNETGRP}
        if [[ ! -z $DBSUBNETGRP ]]; then
            echo "Retrieving VPC security group ID's"
            get_vpc_and_sg $DBSUBNETGRP $EC2_REGION
        fi


    if [[ $ENGINE != "aurora"* ]]
    then
    	read -p "Storage type (default $DEFAULT_DBSTORAGETYPE, io1, io2, gp2, gp3): " DBSTORAGETYPE
		DBSTORAGETYPE=${DBSTORAGETYPE:-$DEFAULT_DBSTORAGETYPE}

    	read -p "Storage size (GiB) (default $DEFAULT_DBSTORAGESIZE): " DBSTORAGESIZE
        DBSTORAGESIZE=${DBSTORAGESIZE:-$DEFAULT_DBSTORAGESIZE}
    fi

    # This tries to automate the correct PIOPS value based on the volume size the user selects
    if [[ $DBSTORAGETYPE == "io1" ]]; then
        if [[ $DBSTORAGESIZE -lt 100 ]] || [[ $DBSTORAGESIZE -gt 64000 ]]; then
            echo "ERROR: Invalid storage size for io1. Please enter a size between 20 and 64000 GB, exiting."
            exit 1
        fi
        MAX_IOPS="--iops $(($DBSTORAGESIZE*50))"
        if [[ $(echo $MAX_IOPS | awk '{print $2}') -ge 256000 ]]; then
            MAX_IOPS="--iops 256000"
        fi
        if [[ $(echo $MAX_IOPS | awk '{print $2}') -le 1000 ]]; then
            MAX_IOPS="--iops 1000"
        fi
    fi

    if [[ $DBSTORAGETYPE == "io2" ]]; then
        if [[ $DBSTORAGESIZE -lt 100 ]] || [[ $DBSTORAGESIZE -gt 64000 ]]; then
            echo "ERROR: Invalid storage size for io2. Please enter a size between 20 and 64000 GB, exiting."
            exit 1
        fi
        MAX_IOPS="--iops $(($DBSTORAGESIZE*100))"
        if [[ $(echo $MAX_IOPS | awk '{print $2}') -ge 256000 ]]; then
            MAX_IOPS="--iops 256000"
        fi
        if [[ $(echo $MAX_IOPS | awk '{print $2}') -le 1000 ]]; then
            MAX_IOPS="--iops 1000"
        fi
    fi
    echo $MAX_IOPS

    if [[ $DBSTORAGETYPE == "gp3" ]]; then
        if [[ $DBSTORAGESIZE -lt 20 ]] || [[ $DBSTORAGESIZE -gt 64000 ]]; then
            echo "ERROR: Invalid storage size for gp3. Please enter a size between 20 and 64000 GB, exiting."
            exit 1
        fi
        # Ref: https://docs.aws.amazon.com/emr/latest/ManagementGuide/emr-plan-storage-gp3-migration-selection.html
        if [[ $DBSTORAGESIZE -lt 400 ]]; then
            MAX_IOPS=""
            GP3_THROUGHPUT=""
        fi
        if [[ $DBSTORAGESIZE -ge 400 ]]; then
            MAX_IOPS="--iops 3000"
            GP3_THROUGHPUT="--storage-throughput 250"
        fi
        if [[ $DBSTORAGESIZE -ge 1000 ]]; then
            MAX_IOPS="--iops $(($DBSTORAGESIZE*3))"
            GP3_THROUGHPUT="--storage-throughput 250"
        fi
fi
    # echo "DEBUG: $MAX_IOPS $GP3_THROUGHPUT"

    read -p "Enable Enhanced Monitoring and Performance Insights (y/ default $DEFAULT_EMPI): " EMPI
	EMPI=${EMPI:-$DEFAULT_EMPI}

    # The PI Key is per region so this gets a bit messy, this will require changes to support additional RDS non-prod regions
    if [[ $EMPI =~ ^[Yy]$ ]]
    then
        if [[ -z $AWS_ACCOUNT_ID ]] || [[ -z $EM_ROLE ]]; then
            echo "ERROR: AWS_ACCOUNT_ID or EM_ROLE is not set, check your manage_db_resources_secrets.sh, exiting."
            exit 1
        fi
	    case "$AWSREGION" in
		us-east-2 | preview)
        		export EMPISTR="--monitoring-role-arn arn:aws:iam::$AWS_ACCOUNT_ID:role/$EM_ROLE --monitoring-interval 1 --enable-performance-insights --performance-insights-kms-key-id arn:aws:kms:us-east-2:$AWS_ACCOUNT_ID:key/$USE2_PI_KEY --performance-insights-retention-period 731"
		;;
        eu-west-1)
        		export EMPISTR="--monitoring-role-arn arn:aws:iam::$AWS_ACCOUNT_ID:role/$EM_ROLE --monitoring-interval 1 --enable-performance-insights --performance-insights-kms-key-id arn:aws:kms:eu-west-1:$AWS_ACCOUNT_ID:key/$EUW1_PI_KEY --performance-insights-retention-period 731"
		;;
        eu-west-2)
        		export EMPISTR="--monitoring-role-arn arn:aws:iam::$AWS_ACCOUNT_ID:role/$EM_ROLE --monitoring-interval 1 --enable-performance-insights --performance-insights-kms-key-id arn:aws:kms:eu-west-2:$AWS_ACCOUNT_ID:key/$EUW2_PI_KEY --performance-insights-retention-period 731"
		;;
        ap-southeast-1)
        	export EMPISTR="--monitoring-role-arn arn:aws:iam::$AWS_ACCOUNT_ID:role/$EM_ROLE --monitoring-interval 1 --enable-performance-insights --performance-insights-kms-key-id arn:aws:kms:ap-southeast-1:$AWS_ACCOUNT_ID:key/$APSE1_PI_KEY --performance-insights-retention-period 731"
		;;
        ap-southeast-2)
        	export EMPISTR="--monitoring-role-arn arn:aws:iam::$AWS_ACCOUNT_ID:role/$EM_ROLE --monitoring-interval 1 --enable-performance-insights --performance-insights-kms-key-id arn:aws:kms:ap-southeast-2:$AWS_ACCOUNT_ID:key/$APSE2_PI_KEY --performance-insights-retention-period 731"
		;;
		*)
			echo "ERROR: No PI Key defined for $RDS_REGION, cannot enable EM/PI for this region, exiting."
			exit 1
	    esac
    else
        export EMPISTR=""
    fi

    if [[ $ENGINE != "aurora"* ]]; then
    	read -p "Do you want to enable MAZ or TAZ ? (y/ default $DEFAULT_HA_ENABLED): " HA_ENABLED
    		HA_ENABLED=${HA_ENABLED:-$DEFAULT_HA_ENABLED}
    
    	if [[ $HA_ENABLED =~ ^[Nn]$ ]]
    	then
        	MULTI_AZ=""
    	else
       		read -p "Enable HA Multi-AZ, supported options maz or taz (default $DEFAULT_HA or taz): " HA
                HA=${HA:-$DEFAULT_HA}
	    
            if [[ $HA == "maz" ]]
            		then
                		MULTI_AZ="--multi-az"
			elif [[ $HA == "taz" ]]
				then
					MULTI_AZ=""
			else
                echo "ERROR: Invalid HA option, exiting"
                exit 1
            fi
    	fi
    fi

    if [[ $DBSTORAGETYPE != "gp"* ]] && [[ MULTI_AZ == "--multi-az" ]]; then
        read -p "Enable Dedicated Log Volume (y/ default $DEFAULT_LOGVOLn): " LOGVOL
        LOGVOL=${LOGVOL:-$DEFAULT_LOGVOL}
        if [[ $LOGVOL =~ ^[Yy]$ ]]; then
            DLV_ENABLED = "--dedicated-log-volume"
            else
            DLV_ENABLED = ""
        fi
    fi

    read -p "Use an existing custom parameter group? (y / default $DEFAULT_CUST_PG): " CUST_PG
        CUST_PG=${CUST_PG:-$DEFAULT_CUST_PG}
        if [[ $CUST_PG =~ ^[Yy]$ ]]; then
            read -p "Enter custom parameter group name: " CUST_PG_NAME
            if [[ $ENGINE == "aurora"* ]] || [[ $HA == "taz" ]]; then
                    CUSTOM_PARAM_GROUP="--db-cluster-parameter-group-name $CUST_PG_NAME"
                else
                    CUSTOM_PARAM_GROUP="--db-parameter-group-name $CUST_PG_NAME"
            fi
        fi


    read -p "Single string text description: " TEST_DESC
        if [[ -z $TEST_DESC ]]
        then
            TESTNAME=""
        else
            TESTNAME="-$TEST_DESC"
        fi

    read -p "Number of test instances to create (default $NUM_INSTANCES) : " NUM_INSTANCES
	NUM_INSTANCES=${NUM_INSTANCES:-$NUM_INSTANCES}

    read -p "Do you want to persist the test instances? (y/default $DEFAULT_PERSIST): " PERSIST
    	PERSIST=${PERSIST:-$DEFAULT_PERSIST}
    if [[ $PERSIST =~ ^[Nn]$ ]]
    then
        export PERSIST_DAYS_TAG=""
    else
        export PERSIST_MAX_DAYS=$DEFAULT_PERSIST_DAYS
        export PERSIST_DAYS_TAG="--tags "Key=max-age-in-days,Value=$PERSIST_MAX_DAYS""
        echo "INFO: Instances will be tagged with max-age-in-days: $PERSIST_MAX_DAYS"
    fi

    echo "Preparing to launch the following resources:  $NUM_INSTANCES instance(s) of Type: $DBCLASS for Engine: $ENGINE Version: $VERSION in Region: $AWSREGION, do you wish to continue? "
    read -p "Continue? (y/n): " CONTINUE
    if [[ $CONTINUE =~ ^[Nn]$ ]]
    then
	echo "Exiting per user request, nothing created"
        exit 0
    fi

    # Creates a logfile
    export LOGFILE="/tmp/manage_db_resources_$(date +%Y%m%d%H%M%S).log"
    
    for i in $(seq 1 $NUM_INSTANCES)
    do
        INSTANCE_ID=$MASTER_USER-$USTR-`echo $VERSION | awk -F"." '{print $1}'`$TESTNAME-$i
        echo "Creating instance $INSTANCE_ID" | tee -a $LOGFILE
        if [[ $ENGINE == "aurora"* ]] 
        then
            CLUSTER_ID=$MASTER_USER-$USTR-cluster-`echo $VERSION | awk -F"." '{print $1}'`$TESTNAME-$i
            INSTANCE_ID=$MASTER_USER-$USTR-aurora-`echo $VERSION | awk -F"." '{print $1}'`$TESTNAME-$i
            create_aurora_cluster
        elif [[ $HA == "taz" ]]
        then
            create_taz_instance
        else
            create_rds_instance
        fi
    done
}

# Setup support for the specific features supported by the script
    
# Keep this kind of secure, pull in the user/account specific data from a different file
# Sample file: ~/.manage_db_resources_secrets.sh
# cat $HOME/.manage_db_resources_secrets.sh
# Begin sample file
#       #!/bin/sh
#       # Set the following environment variables to match your environment and needs
#       export MASTER_USER=$USER
#       export MASTER_PASSWORD=SomePassword
#       export DBPORT=5432
#       export AWS_ACCOUNT_ID=1234567890
#       export EM_ROLE=rds-monitoring-role
#       # PI Keys are per region so this is a bit messy, if you add regions here there is a case statement below which needs updating
#       export USW2_PI_KEY="abc123-def456-ghi789"
#       export USE1_PI_KEY="zaq321-wsx654-edc987"
#       export USE2_PI_KEY=""
#       export EUW1_PI_KEY=""
#       export EUW2_PI_KEY=""
#       export APSE1_PI_KEY=""
#       export APSE2_PI_KEY=""
# End of sample file

SECRETS_FILE="$HOME/.manage_db_resources_secrets.sh"
# If the file does not exist let's try to help the user create it
if [[ -f $SECRETS_FILE ]]; then
        # Check if the file was edited with the user's details
        if grep "AWS_ACCOUNT_ID=1234567890" $SECRETS_FILE > /dev/null; then
            echo "ERROR: The $SECRETS_FILE file does not contain the expected variables, exiting."
            echo "HINT: Make sure you edit the file with your details before running the script."
            echo ""
            exit 1
        fi
        # echo "INFO: Sourcing user/account specific information from: $SECRETS_FILE"
        source $SECRETS_FILE
    else
        echo "ERROR: The user/account specific information not found in: $SECRETS_FILE."
        echo "HINT: Starting script onboarding helper function."
        echo ""
        help_onboarding
fi

if [[ ! -z "$1" ]]; then
    case $1 in
        --list)
            select_region
            describe_db_resources
        ;;
        --create)
            select_region
            main
        ;;
        --delete)
            select_region
            delete_db_resources
        ;;
        --reboot)
            select_region
            reboot_db_resources
        ;;
        --stop)
            select_region
            stop_db_resources
        ;;
        --start)
            select_region
            start_db_resources
        ;;
        --create-ec2)
            select_region
            create_client_for_db_resource
        ;;
        --frugal)
            get_frugal
        ;;
        --list-versions)
            select_region
            list_db_versions
        ;;
        --list-upgrade-paths)
            select_region
            list_db_upgrade_paths
        ;;
        --list-subnet-groups)
            select_region
            list_db_subnet_groups
        ;;
        --list-param-groups)
            select_region
            list_db_param_groups
        ;;
        --help | -h)
        print_help
        ;;
        *)
        echo "ERROR: Argument $1 not recognized, check supported arguments using --help, exiting"
        exit 1
    esac
    else 
    echo "WARNING: Missing required argument, printing help for you, exiting"
    print_help
    exit 1
fi
