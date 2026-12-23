// Copyright (c) Microsoft Corporation.
// Licensed under the MIT License.

import { finOpsToolkitVersion, HubAppProperties, isSupportedVersion, privateRoutingForLinkedServices } from '../../fx/hub-types.bicep'
import { AppMetadata as CoreMetadata } from '../Core/metadata.bicep'

metadata hubApp = {
  id: 'Microsoft.FinOpsHubs.AmazonS3'
  version: '$$ftkver$$'
  dependencies: ['Microsoft.FinOpsHubs.Core']
}


//==============================================================================
// Parameters
//==============================================================================

@description('Required. FinOps hub app getting deployed.')
param app HubAppProperties

@description('Required. Metadata describing shared resources from the Core app. Must be v13 or higher.')
@validate(x => isSupportedVersion(x.version, '13.0', ''), 'Core app version must be 13.0 or higher.')
param core CoreMetadata

@description('Required. AWS account ID that owns the export. Used as the scope folder in the ingestion container.')
@minLength(1)
param accountId string

@description('Required. Name of the S3 bucket the AWS data export is delivered to.')
@minLength(1)
param bucketName string

@description('Required. Path of the AWS data export in the S3 bucket, including the export name (for example, "focus/my-export"). This is the folder that contains the "data" and "metadata" folders.')
@minLength(1)
param exportPath string

@description('Required. Access key ID for an IAM user with read access to the S3 bucket.')
@minLength(1)
param accessKeyId string

@description('Required. Secret access key for the IAM user. Stored in Key Vault.')
@secure()
param secretAccessKey string


//==============================================================================
// Variables
//==============================================================================

var AWS = 'aws'

var secretName = '${toLower(app.hub.name)}-aws-s3-secret-access-key'

// AWS names the manifest file after the export, which is the last segment of the export path
var exportName = last(split(exportPath, '/'))

// AWS writes the partition folder in lowercase and S3 paths are case-sensitive
var partitionFolder = 'billing_period='

// Data Factory expressions used by multiple activities
var sourceDataFolder = '@concat(\'${exportPath}/data/${partitionFolder}\', pipeline().parameters.billingPeriod)'
var sourceMetadataFolder = '@concat(\'${exportPath}/metadata/${partitionFolder}\', pipeline().parameters.billingPeriod)'
var destinationFolder = '@concat(\'Costs/\', replace(pipeline().parameters.billingPeriod, \'-\', \'/\'), \'/${AWS}/${accountId}\')'


//==============================================================================
// Resources
//==============================================================================

// Register app
module appRegistration '../../fx/hub-app.bicep' = {
  name: 'Microsoft.FinOpsHubs.AmazonS3_Register'
  params: {
    app: app
    version: finOpsToolkitVersion
    features: [
      'DataFactory'  // S3 linked service, datasets, and pipelines
      'KeyVault'     // AWS secret access key
      'Storage'      // Write to the ingestion container
    ]
  }
}

// Key Vault secret
module keyVault_awsSecret '../../fx/hub-vault.bicep' = {
  name: 'Microsoft.FinOpsHubs.AmazonS3_KeyVault.Secret'
  dependsOn: [appRegistration]  // Wait for Key Vault to be created
  params: {
    vaultName: app.keyVault
    secretName: secretName
    secretValue: secretAccessKey
  }
}

// Get data factory instance
resource dataFactory 'Microsoft.DataFactory/factories@2018-06-01' existing = {
  name: app.dataFactory
  dependsOn: [appRegistration]
}

//------------------------------------------------------------------------------
// Linked service
//------------------------------------------------------------------------------

// cSpell:ignore linkedservices
resource linkedService_s3 'Microsoft.DataFactory/factories/linkedservices@2018-06-01' = {
  name: 'amazonS3'
  parent: dataFactory
  dependsOn: [keyVault_awsSecret]
  properties: {
    annotations: []
    parameters: {}
    type: 'AmazonS3'
    typeProperties: {
      authenticationType: 'AccessKey'
      accessKeyId: accessKeyId
      secretAccessKey: {
        type: 'AzureKeyVaultSecret'
        store: {
          referenceName: app.keyVault
          type: 'LinkedServiceReference'
        }
        secretName: secretName
      }
    }
    ...privateRoutingForLinkedServices(app.hub)
  }
}

//------------------------------------------------------------------------------
// Datasets
// Binary is used on both sides so files are copied as is. AWS uses parquet MAP
// columns, which Data Factory would change if it read and rewrote the files.
//------------------------------------------------------------------------------

// Folder in S3
resource dataset_s3_files 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  name: '${AWS}_exports_files'
  parent: dataFactory
  properties: {
    annotations: []
    parameters: {
      folderPath: {
        type: 'String'
      }
    }
    type: 'Binary'
    typeProperties: {
      location: {
        type: 'AmazonS3Location'
        bucketName: bucketName
        folderPath: {
          value: '@dataset().folderPath'
          type: 'Expression'
        }
      }
    }
    linkedServiceName: {
      parameters: {}
      referenceName: linkedService_s3.name
      type: 'LinkedServiceReference'
    }
  }
}

// Single file in S3
resource dataset_s3 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  name: '${AWS}_exports'
  parent: dataFactory
  properties: {
    annotations: []
    parameters: {
      fileName: {
        type: 'String'
      }
      folderPath: {
        type: 'String'
      }
    }
    type: 'Binary'
    typeProperties: {
      location: {
        type: 'AmazonS3Location'
        bucketName: bucketName
        fileName: {
          value: '@dataset().fileName'
          type: 'Expression'
        }
        folderPath: {
          value: '@dataset().folderPath'
          type: 'Expression'
        }
      }
    }
    linkedServiceName: {
      parameters: {}
      referenceName: linkedService_s3.name
      type: 'LinkedServiceReference'
    }
  }
}

// Folder in the ingestion container
resource dataset_ingestion_files 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  name: '${AWS}_ingestion_files'
  parent: dataFactory
  properties: {
    annotations: []
    parameters: {
      folderPath: {
        type: 'String'
      }
    }
    type: 'Binary'
    typeProperties: {
      location: {
        type: 'AzureBlobFSLocation'
        fileSystem: core.containers.ingestion
        folderPath: {
          value: '@dataset().folderPath'
          type: 'Expression'
        }
      }
    }
    linkedServiceName: {
      parameters: {}
      referenceName: app.storage
      type: 'LinkedServiceReference'
    }
  }
}

// Single file in the ingestion container
resource dataset_ingestion 'Microsoft.DataFactory/factories/datasets@2018-06-01' = {
  name: '${AWS}_ingestion'
  parent: dataFactory
  properties: {
    annotations: []
    parameters: {
      fileName: {
        type: 'String'
      }
      folderPath: {
        type: 'String'
      }
    }
    type: 'Binary'
    typeProperties: {
      location: {
        type: 'AzureBlobFSLocation'
        fileSystem: core.containers.ingestion
        fileName: {
          value: '@dataset().fileName'
          type: 'Expression'
        }
        folderPath: {
          value: '@dataset().folderPath'
          type: 'Expression'
        }
      }
    }
    linkedServiceName: {
      parameters: {}
      referenceName: app.storage
      type: 'LinkedServiceReference'
    }
  }
}

//------------------------------------------------------------------------------
// aws_ETL_ingestion pipeline
// Copies one billing period from S3 to the ingestion container
//------------------------------------------------------------------------------

resource pipeline_ToIngestion 'Microsoft.DataFactory/factories/pipelines@2018-06-01' = {
  name: '${AWS}_ETL_${core.containers.ingestion}'
  parent: dataFactory
  properties: {
    activities: [
      { // Get Exported Files
        name: 'Get Exported Files'
        description: 'List the files AWS delivered for the billing period. Returns nothing if the folder does not exist.'
        type: 'GetMetadata'
        dependsOn: []
        policy: {
          timeout: '0.00:30:00'
          retry: 2
          retryIntervalInSeconds: 60
          secureOutput: false
          secureInput: false
        }
        userProperties: []
        typeProperties: {
          dataset: {
            referenceName: dataset_s3_files.name
            type: 'DatasetReference'
            parameters: {
              folderPath: {
                value: sourceDataFolder
                type: 'Expression'
              }
            }
          }
          fieldList: [
            'exists'
            'childItems'
          ]
          storeSettings: {
            type: 'AmazonS3ReadSettings'
            recursive: false
          }
          formatSettings: {
            type: 'BinaryReadSettings'
          }
        }
      }
      { // Filter Parquet Files
        name: 'Filter Parquet Files'
        type: 'Filter'
        dependsOn: [
          {
            activity: 'Get Exported Files'
            dependencyConditions: ['Succeeded']
          }
        ]
        userProperties: []
        typeProperties: {
          items: {
            value: '@coalesce(activity(\'Get Exported Files\').output?.childItems, json(\'[]\'))'
            type: 'Expression'
          }
          condition: {
            value: '@and(equals(item().type, \'File\'), endsWith(item().name, \'.parquet\'))'
            type: 'Expression'
          }
        }
      }
      { // Copy Files
        name: 'Copy Files'
        type: 'ForEach'
        dependsOn: [
          {
            activity: 'Filter Parquet Files'
            dependencyConditions: ['Succeeded']
          }
        ]
        userProperties: []
        typeProperties: {
          items: {
            value: '@activity(\'Filter Parquet Files\').output.Value'
            type: 'Expression'
          }
          batchCount: 4
          isSequential: false
          activities: [
            { // Copy File
              name: 'Copy File'
              type: 'Copy'
              dependsOn: []
              policy: {
                timeout: '0.02:00:00'
                retry: 2
                retryIntervalInSeconds: 60
                secureOutput: false
                secureInput: false
              }
              userProperties: []
              typeProperties: {
                source: {
                  type: 'BinarySource'
                  storeSettings: {
                    type: 'AmazonS3ReadSettings'
                    recursive: false
                  }
                  formatSettings: {
                    type: 'BinaryReadSettings'
                  }
                }
                sink: {
                  type: 'BinarySink'
                  storeSettings: {
                    type: 'AzureBlobFSWriteSettings'
                  }
                }
                enableStaging: false
              }
              inputs: [
                {
                  referenceName: dataset_s3.name
                  type: 'DatasetReference'
                  parameters: {
                    fileName: {
                      value: '@item().name'
                      type: 'Expression'
                    }
                    folderPath: {
                      value: sourceDataFolder
                      type: 'Expression'
                    }
                  }
                }
              ]
              outputs: [
                {
                  referenceName: dataset_ingestion.name
                  type: 'DatasetReference'
                  parameters: {
                    fileName: {
                      value: '@concat(pipeline().RunId, \'${core.ingestionIdFileNameSeparator}\', item().name)'
                      type: 'Expression'
                    }
                    folderPath: {
                      value: destinationFolder
                      type: 'Expression'
                    }
                  }
                }
              ]
            }
          ]
        }
      }
      { // If Files Copied
        name: 'If Files Copied'
        description: 'Skip billing periods without files so existing data is not removed.'
        type: 'IfCondition'
        dependsOn: [
          {
            activity: 'Copy Files'
            dependencyConditions: ['Succeeded']
          }
        ]
        userProperties: []
        typeProperties: {
          expression: {
            value: '@greater(activity(\'Filter Parquet Files\').output.FilteredItemsCount, 0)'
            type: 'Expression'
          }
          ifTrueActivities: [
            { // Delete Old Ingested Files
              name: 'Delete Old Ingested Files'
              description: 'Delete files from previous runs. Files with different ingestion IDs in the same folder drop each other\'s rows in Data Explorer. Only files last modified before this run started are deleted.'
              type: 'Delete'
              dependsOn: []
              policy: {
                timeout: '0.00:30:00'
                retry: 2
                retryIntervalInSeconds: 60
                secureOutput: false
                secureInput: false
              }
              userProperties: []
              typeProperties: {
                dataset: {
                  referenceName: dataset_ingestion_files.name
                  type: 'DatasetReference'
                  parameters: {
                    folderPath: {
                      value: destinationFolder
                      type: 'Expression'
                    }
                  }
                }
                enableLogging: false
                storeSettings: {
                  type: 'AzureBlobFSReadSettings'
                  recursive: false
                  wildcardFileName: '*.parquet'
                  modifiedDatetimeEnd: {
                    value: '@pipeline().TriggerTime'
                    type: 'Expression'
                  }
                  enablePartitionDiscovery: false
                }
              }
            }
            { // Copy Manifest
              name: 'Copy Manifest'
              description: 'Copy the AWS manifest last to trigger ingestion. The content is not used, but the file must not be empty.'
              type: 'Copy'
              dependsOn: [
                {
                  activity: 'Delete Old Ingested Files'
                  dependencyConditions: ['Succeeded']
                }
              ]
              policy: {
                timeout: '0.00:30:00'
                retry: 2
                retryIntervalInSeconds: 60
                secureOutput: false
                secureInput: false
              }
              userProperties: []
              typeProperties: {
                source: {
                  type: 'BinarySource'
                  storeSettings: {
                    type: 'AmazonS3ReadSettings'
                    recursive: false
                  }
                  formatSettings: {
                    type: 'BinaryReadSettings'
                  }
                }
                sink: {
                  type: 'BinarySink'
                  storeSettings: {
                    type: 'AzureBlobFSWriteSettings'
                  }
                }
                enableStaging: false
              }
              inputs: [
                {
                  referenceName: dataset_s3.name
                  type: 'DatasetReference'
                  parameters: {
                    fileName: '${exportName}-Manifest.json'
                    folderPath: {
                      value: sourceMetadataFolder
                      type: 'Expression'
                    }
                  }
                }
              ]
              outputs: [
                {
                  referenceName: dataset_ingestion.name
                  type: 'DatasetReference'
                  parameters: {
                    fileName: 'manifest.json'
                    folderPath: {
                      value: destinationFolder
                      type: 'Expression'
                    }
                  }
                }
              ]
            }
          ]
        }
      }
    ]
    parameters: {
      billingPeriod: {
        type: 'String'
      }
    }
    annotations: []
  }
}

//------------------------------------------------------------------------------
// aws_ExecuteETL pipeline
// Runs aws_ETL_ingestion for the current and previous months
//------------------------------------------------------------------------------

resource pipeline_ExecuteETL 'Microsoft.DataFactory/factories/pipelines@2018-06-01' = {
  name: '${AWS}_ExecuteETL'
  parent: dataFactory
  properties: {
    concurrency: 1  // Overlapping runs would delete each other's files
    activities: [
      { // For Each Month
        name: 'For Each Month'
        type: 'ForEach'
        dependsOn: []
        userProperties: []
        typeProperties: {
          items: {
            value: '@range(0, add(pipeline().parameters.monthsBack, 1))'
            type: 'Expression'
          }
          batchCount: 4
          isSequential: false
          activities: [
            { // Ingest Month
              name: 'Ingest Month'
              type: 'ExecutePipeline'
              dependsOn: []
              policy: {
                secureInput: false
              }
              userProperties: []
              typeProperties: {
                pipeline: {
                  referenceName: pipeline_ToIngestion.name
                  type: 'PipelineReference'
                }
                waitOnCompletion: true
                parameters: {
                  billingPeriod: {
                    value: '@formatDateTime(subtractFromTime(startOfMonth(utcNow()), item(), \'Month\'), \'yyyy-MM\')'
                    type: 'Expression'
                  }
                }
              }
            }
          ]
        }
      }
    ]
    parameters: {
      monthsBack: {
        type: 'Int'
        defaultValue: 1  // AWS can still change the previous month after it ends
      }
    }
    annotations: []
  }
}

//------------------------------------------------------------------------------
// Trigger
//------------------------------------------------------------------------------

resource trigger_DailySchedule 'Microsoft.DataFactory/factories/triggers@2018-06-01' = {
  name: '${AWS}_DailySchedule'
  parent: dataFactory
  properties: {
    pipelines: [
      {
        pipelineReference: {
          referenceName: pipeline_ExecuteETL.name
          type: 'PipelineReference'
        }
        parameters: {}
      }
    ]
    type: 'ScheduleTrigger'
    typeProperties: {
      recurrence: {
        frequency: 'Hour'
        interval: 24
        startTime: '2023-01-01T08:00:00Z'
        timeZone: 'UTC'
      }
    }
  }
}


//==============================================================================
// Outputs
//==============================================================================

@description('Properties of the hub app.')
output app HubAppProperties = app
