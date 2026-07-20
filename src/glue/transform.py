import sys
import boto3
from urllib.parse import urlparse
from awsglue.transforms import *
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext
from awsglue.context import GlueContext
from awsglue.job import Job

# Get parameters passed from Terraform default_arguments
args = getResolvedOptions(sys.argv, ['JOB_NAME', 'DATABASE_NAME', 'OUTPUT_PATH'])

sc = SparkContext()
glueContext = GlueContext(sc)
spark = glueContext.spark_session
job = Job(glueContext)
job.init(args['JOB_NAME'], args)

datasource = glueContext.create_dynamic_frame.from_catalog(
    database = args['DATABASE_NAME'], 
    table_name = "processed"
)

drop_column = DropFields.apply(frame = datasource, paths = ["icon"])

# Write CSV with column headers included
glueContext.write_dynamic_frame.from_options(
    frame = drop_column,
    connection_type = "s3",
    connection_options = {"path": args['OUTPUT_PATH']},
    format = "csv",
    format_options = {"writeHeader": True}
)

job.commit()

# --- Post-Processing: Rename part file to data.csv & cleanup _SUCCESS ---
parsed_url = urlparse(args['OUTPUT_PATH'])
bucket_name = parsed_url.netloc
prefix = parsed_url.path.lstrip('/')
if prefix and not prefix.endswith('/'):
    prefix += '/'

s3 = boto3.client('s3')
response = s3.list_objects_v2(Bucket=bucket_name, Prefix=prefix)

if 'Contents' in response:
    for obj in response['Contents']:
        key = obj['Key']
        
        # Delete empty metadata file
        if key.endswith('_SUCCESS'):
            s3.delete_object(Bucket=bucket_name, Key=key)
            
        # Copy part- file to data.csv and delete the original part- file
        elif 'part-' in key and not key.endswith('.csv'):
            s3.copy_object(
                Bucket=bucket_name,
                CopySource={'Bucket': bucket_name, 'Key': key},
                Key=f"{prefix}data.csv"
            )
            s3.delete_object(Bucket=bucket_name, Key=key)