# fiapx-infra-db

Terraform para provisionar o RDS PostgreSQL do FIAP X e criar os bancos e as credenciais de cada serviço.

## Arquitetura

- RDS `db.t4g.micro`, em uma única zona de disponibilidade, criptografado e sem acesso público, nas sub-redes privadas criadas pelo `fiapx-infra-k8s`.
- A porta PostgreSQL 5432 aceita conexões somente do grupo de segurança dos nós de trabalho do EKS.
- O RDS gerencia a senha mestra no Secrets Manager. Cada serviço que possui banco recebe um segredo com credenciais próprias:
  `identity-service` (`identity_db`), `video-api` (`video_db`) e `notification-service` (`notification_db`).
  O `video-processor` não usa banco de dados.
- O endereço, a porta, os nomes dos bancos e os ARNs dos segredos são publicados como saídas do Terraform e parâmetros SSM sem informações secretas em `/fiapx/database/`.

O VPC e o cluster EKS do `fiapx-infra-k8s` precisam existir antes de aplicar este repositório. O Terraform localiza esses recursos pelo nome `fiapx` e pela tag `kubernetes.io/role/internal-elb=1` nas sub-redes privadas, conforme a configuração atual do EKS.

## Provisionamento

Use um bucket S3 existente, criptografado e com versionamento para armazenar o estado do Terraform. O estado contém as senhas geradas dos serviços, pois o Terraform gerencia as versões dos segredos no Secrets Manager. Restrinja o acesso ao bucket e não use estado local em ambientes compartilhados. O bucket de estado é independente do bucket S3 da aplicação.

```powershell
Copy-Item backend.hcl.example backend.hcl
# Informe em backend.hcl o nome do bucket de estado existente.
terraform init -backend-config=backend.hcl
terraform fmt -check -recursive
terraform validate
terraform plan
./scripts/apply.ps1
```

Defina `TF_VAR_postgres_engine_version` se a versão menor padrão do PostgreSQL 17 não estiver disponível na região escolhida. O segredo da senha mestra gerenciado pelo RDS e os segredos das senhas dos serviços são criados sem informar credenciais em variáveis do Terraform ou na linha de comando.

O script `scripts/apply.ps1` aplica o Terraform e, em seguida, executa a inicialização SQL. Execute-o em uma tarefa ou pipeline com credenciais AWS e acesso de rede ao RDS privado. Como o grupo de segurança do RDS permite conexões apenas do grupo de segurança dos nós de trabalho do EKS, execute a inicialização em um pod/tarefa do cluster ou em um executor na VPC associado a esse grupo de segurança.

## Criação dos bancos lógicos

O script SQL idempotente cria os papéis e os bancos dos serviços, revoga o acesso de `PUBLIC` e o acesso cruzado entre serviços e define cada papel como proprietário do próprio banco. Os nomes dos bancos, dos papéis e das variáveis de ambiente das senhas correspondem aos usados pelo inicializador PostgreSQL local do Compose no repositório `fiapx`.

Para executar novamente a inicialização sem aplicar o Terraform:

```powershell
./scripts/create-databases.ps1
```

O script requer saídas do Terraform, AWS CLI com permissão `secretsmanager:GetSecretValue` para os ARNs dos segredos, `psql` e acesso de rede ao RDS pelo grupo de segurança dos nós de trabalho do EKS. Ele carrega os valores dos segredos em variáveis de ambiente do processo, sem incluí-los nos argumentos da linha de comando, exige TLS na conexão com o RDS e não imprime as credenciais. O SQL pode ser executado novamente com segurança: sincroniza as senhas dos papéis com o Secrets Manager e preserva a propriedade e os limites de acesso entre os bancos.

## Pipeline (GitHub Actions)

O workflow `.github/workflows/terraform.yml` roda em todo PR e em todo push na `main`:

| Job | Quando | O que faz |
|---|---|---|
| Format, lint & validate | PR e `main` | `terraform fmt -check`, TFLint (regras do Terraform e da AWS, `.tflint.hcl`) e `terraform validate`, sem credenciais AWS |
| Plan | PR, com a role configurada | `terraform plan` com o state remoto e um comentário no PR, atualizado a cada push |
| Terraform apply | push na `main`, com a role configurada | gera o plan, mostra no summary e aplica esse plan depois da aprovação do environment `aws` |

Configuração no repositório (Settings → Secrets and variables → Actions → Variables):

| Variável | Valor |
|---|---|
| `AWS_TERRAFORM_ROLE_ARN` | role assumida por OIDC (criada no `fiapx-infra-k8s`). Enquanto não existir, só o job de validação roda |
| `TF_STATE_BUCKET` | bucket do state remoto (o mesmo de `backend.hcl`) |
| `AWS_REGION` | opcional, padrão `us-east-1` |

O environment `aws` precisa existir **com required reviewers e restrito à `main`** antes do primeiro apply; sem isso o GitHub o cria sem proteção e o apply roda sem aprovação. O state fica criptografado (`encrypt=true`) e travado por lockfile no S3.

A criação dos bancos e papéis (`scripts/create-databases.*`) continua fora do pipeline: ela precisa rodar dentro da VPC (ver [Criação dos bancos lógicos](#criação-dos-bancos-lógicos)).

## Saídas e integração com o EKS

`terraform output` exibe o endereço privado, a porta, os nomes dos bancos, o ARN do segredo mestre e um ARN de segredo por serviço com banco. Metadados sem segredo e os ARNs dos segredos dos serviços também são publicados como parâmetros SSM do tipo `String`.

Os papéis IAM das cargas de trabalho no EKS devem receber acesso somente ao segredo do próprio serviço e aos caminhos SSM necessários. Não forneça o segredo mestre às aplicações.

## Destruição e custos

A instância usa uma única zona de disponibilidade e tem a proteção contra exclusão desabilitada para permitir o uso temporário do ambiente do projeto. `terraform destroy` não cria snapshot final e exclui permanentemente os dados do RDS. Execute-o somente quando o banco não for mais necessário.

## Arquivos principais

- `main.tf`: descoberta do VPC/EKS, RDS privado, grupo de segurança, segredos dos serviços e metadados SSM.
- `scripts/apply.ps1`: aplica o Terraform e executa a inicialização SQL em sequência.
- `scripts/create-databases.sql`: inicialização idempotente dos papéis e dos bancos PostgreSQL.
- `scripts/create-databases.ps1`: obtém os segredos e executa o SQL em uma tarefa/executor com acesso de rede ao RDS.
