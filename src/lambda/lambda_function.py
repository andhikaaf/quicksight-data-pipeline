import boto3
import csv
import io
import os

s3 = boto3.client('s3')
glue = boto3.client('glue')

def lambda_handler(event, context):
    bucket_name = event['Records'][0]['s3']['bucket']['name']
    file_key = event['Records'][0]['s3']['object']['key']
    processed_bucket = os.environ.get('PROCESSED_BUCKET')
    
    try:
        response = s3.get_object(Bucket=bucket_name, Key=file_key)
        csv_content = response['Body'].read().decode('utf-8')
        
        processed_rows = []
        reader = csv.reader(io.StringIO(csv_content))
        header = next(reader)
        for row in reader:
            if all(row):
                processed_rows.append(row)
                
        output_csv = io.StringIO()
        writer = csv.writer(output_csv)
        writer.writerow(header)
        writer.writerows(processed_rows)
        
        processed_file_key = file_key.replace('raw/', 'processed/')
        s3.put_object(
            Bucket=processed_bucket,
            Key=processed_file_key,
            Body=output_csv.getvalue()
        )
        print(f"Processed file uploaded to: {processed_file_key}")
        
        # Start the Glue crawler automatically
        glue.start_crawler(Name='ProcessedCSVDataCrawler')
        print("Triggered ProcessedCSVDataCrawler successfully.")
        
    except Exception as e:
        print(f"Error processing file: {str(e)}")
        raise