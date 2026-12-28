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

Antes de começar, instale Terraform, AWS CLI e `psql` (cliente PostgreSQL). Para usar os scripts Bash, instale Bash e `jq`; para os scripts PowerShell, instale PowerShell 7 (`pwsh`). Assim, os scripts podem ser executados em macOS/Linux sem depender de `pwsh` se você optar pela versão Bash.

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

Em macOS/Linux, ou em qualquer ambiente com Bash, use os equivalentes:

```bash
cp backend.hcl.example backend.hcl
# Informe em backend.hcl o nome do bucket de estado existente.
terraform init -backend-config=backend.hcl
terraform fmt -check -recursive
terraform validate
terraform plan
bash ./scripts/apply.sh
```

Defina `TF_VAR_postgres_engine_version` se a versão menor padrão do PostgreSQL 17 não estiver disponível na região escolhida. O segredo da senha mestra gerenciado pelo RDS e os segredos das senhas dos serviços são criados sem informar credenciais em variáveis do Terraform ou na linha de comando.

Os scripts `scripts/apply.ps1` e `scripts/apply.sh` aplicam o Terraform e, em seguida, executam a inicialização SQL. Execute um deles em uma tarefa ou pipeline com credenciais AWS e acesso de rede ao RDS privado. Como o grupo de segurança do RDS permite conexões apenas do grupo de segurança dos nós de trabalho do EKS, a inicialização não pode ser executada de uma máquina local fora da VPC.

Um caminho é executar um Job ou pod temporário no EKS, usando uma imagem que contenha Terraform, AWS CLI, `psql` e as dependências do script escolhido (Bash e `jq`, ou PowerShell 7). Faça checkout ou monte este repositório no container, inicialize o backend do Terraform e execute `bash ./scripts/apply.sh` ou `pwsh -File ./scripts/apply.ps1` (use `bash ./scripts/create-databases.sh` ou `pwsh -File ./scripts/create-databases.ps1` para repetir somente a inicialização). Associe ao executor um perfil IAM/workload identity com permissão `secretsmanager:GetSecretValue` para os segredos necessários e garanta que a conexão do pod use o SG dos nós de trabalho do EKS, que é o único permitido pelo SG do RDS. Alternativamente, use um executor dentro da VPC associado a esse mesmo SG. Não passe senhas como argumentos de comandos ou variáveis `kubectl`.

Este repositório não provisiona esse Job/pod, a imagem do executor ou sua identidade IAM; esses componentes precisam ser configurados separadamente no `fiapx-infra-k8s` ou no pipeline escolhido.

### Exemplo manual com Job temporário

Se o cluster já tiver um mecanismo aprovado para sincronizar segredos do Secrets Manager para Kubernetes, crie no namespace `default` o Secret `db-init-credentials` com as chaves `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `IDENTITY_DB_PASSWORD`, `VIDEO_DB_PASSWORD` e `NOTIFICATION_DB_PASSWORD`. Os valores de conexão vêm do segredo mestre do RDS; as três senhas de serviço vêm dos segredos correspondentes. Restrinja o acesso ao Secret por RBAC e proteja os dados em repouso no cluster. Não passe senhas em argumentos `kubectl` nem as salve em arquivos versionados.

O exemplo abaixo publica o SQL como ConfigMap e cria um Job descartável. O pod precisa usar o grupo de segurança dos nós de trabalho do EKS, que é o grupo autorizado pelo SG do RDS:

```bash
kubectl create configmap db-init-sql \
  --from-file=create-databases.sql=./scripts/create-databases.sql \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -f - <<'YAML'
apiVersion: batch/v1
kind: Job
metadata:
  name: db-init
  namespace: default
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 300
  template:
    spec:
      automountServiceAccountToken: false
      restartPolicy: Never
      containers:
        - name: db-init
          image: postgres:17
          command: ["psql"]
          args:
            - "-X"
            - "--no-password"
            - "--set=ON_ERROR_STOP=1"
            - "--file=/sql/create-databases.sql"
          envFrom:
            - secretRef:
                name: db-init-credentials
          env:
            - name: PGDATABASE
              value: postgres
            - name: PGSSLMODE
              value: require
          volumeMounts:
            - name: sql
              mountPath: /sql
              readOnly: true
      volumes:
        - name: sql
          configMap:
            name: db-init-sql
YAML

if ! kubectl wait --for=condition=complete --timeout=5m job/db-init; then
  kubectl logs job/db-init || true
  kubectl delete configmap db-init-sql
  exit 1
fi
kubectl logs job/db-init
kubectl delete configmap db-init-sql
```

O Job falha se o `psql` ou o SQL falhar; o TTL remove o Job após a conclusão. O ConfigMap é removido ao final do exemplo. Para repetir, confirme que o Job anterior foi removido pelo TTL antes de reaplicar.

## Criação dos bancos lógicos

O script SQL idempotente cria os papéis e os bancos dos serviços, revoga o acesso de `PUBLIC` e o acesso cruzado entre serviços e define cada papel como proprietário do próprio banco. Os nomes dos bancos, dos papéis e das variáveis de ambiente das senhas correspondem aos usados pelo inicializador PostgreSQL local do Compose no repositório `fiapx`.

Para executar novamente a inicialização sem aplicar o Terraform:

```powershell
./scripts/create-databases.ps1
```

Para Bash, execute:

```bash
bash ./scripts/create-databases.sh
```

Os scripts de inicialização requerem saídas do Terraform, AWS CLI com permissão `secretsmanager:GetSecretValue` para os ARNs dos segredos, `psql` e acesso de rede ao RDS pelo grupo de segurança dos nós de trabalho do EKS. A versão Bash também requer `jq`. Os scripts carregam os valores dos segredos em variáveis de ambiente do processo, sem incluí-los nos argumentos da linha de comando, exigem TLS na conexão com o RDS e não imprimem as credenciais. O SQL pode ser executado novamente com segurança: sincroniza as senhas dos papéis com o Secrets Manager e preserva a propriedade e os limites de acesso entre os bancos.

O `terraform init` precisa ter sido executado no checkout antes de rodar qualquer script `create-databases`, pois eles leem as saídas do estado Terraform.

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

## Armazenamento de vídeos

O bucket `fiapx-videos-<environment>` é criado privado, com Block Public Access, ownership `BucketOwnerEnforced` e SSE-S3. O versionamento não é habilitado e a política nega requisições sem HTTPS. Os logs de acesso são enviados a um bucket privado separado, criptografado com SSE-S3, e expiram após 90 dias. O lifecycle do bucket de vídeos remove objetos em `uploads/` após 7 dias, objetos em `results/` após 30 dias e aborta uploads multipart incompletos após 1 dia.

Antes do `terraform plan`, informe a origem exata do front/demo e os ARNs das roles de workload da `video-api` e do `video-processor`. A issue [FiapXHacka/fiapx-infra-k8s#3](https://github.com/FiapXHacka/fiapx-infra-k8s/issues/3), que provisiona essas roles (IRSA/Pod Identity), ainda precisa ser concluída e aplicada; enquanto isso, os outputs `video_api_irsa_role_arn` e `video_processor_irsa_role_arn` podem não estar disponíveis. Depois de implementados, obtenha os valores com `terraform output video_api_irsa_role_arn` e `terraform output video_processor_irsa_role_arn` no repositório `fiapx-infra-k8s`. São os ARNs das roles assumidas pelos pods, não a role OIDC usada pelo GitHub Actions.

A variável CORS recebe uma lista JSON, por exemplo `["http://localhost:5173"]` durante desenvolvimento ou `["https://demo.example.com"]` quando o front estiver publicado. O CORS aceita somente `PUT` e `GET` dessas origens; não use `*`. Até existir uma origem publicada, mantenha apenas as origens locais necessárias para a página de teste.

A política do bucket permite à `video-api` gravar e validar (HEAD) objetos em `uploads/` e ler `results/`; ao `video-processor`, ler `uploads/` para o readiness check, consultar resultados existentes e gravar/gerenciar multipart em `results/`. Ambas as roles têm `s3:ListBucket` sem condição de prefixo para que `HeadObject` em uma chave inexistente retorne `404`, em vez de `403`. Os outputs `video_bucket_name` e `video_bucket_arn` identificam o bucket para as aplicações.

## Destruição e custos

A instância usa uma única zona de disponibilidade e tem a proteção contra exclusão desabilitada para permitir o uso temporário do ambiente do projeto. `terraform destroy` não cria snapshot final e exclui permanentemente os dados do RDS. Execute-o somente quando o banco não for mais necessário.

Destrua os recursos deste repositório antes de destruir o `fiapx-infra-k8s`: o RDS usa a VPC e as sub-redes privadas criadas por ele, e elas não podem ser removidas enquanto estiverem em uso.

## Arquivos principais

- `main.tf`: descoberta do VPC/EKS, RDS privado, grupo de segurança, segredos dos serviços e metadados SSM.
- Recursos S3 em `main.tf`: bucket privado de vídeos, criptografia, CORS, lifecycle e política de acesso.
- `scripts/apply.ps1`: aplica o Terraform e executa a inicialização SQL em sequência.
- `scripts/apply.sh`: equivalente Bash de `apply.ps1`.
- `scripts/create-databases.sql`: inicialização idempotente dos papéis e dos bancos PostgreSQL.
- `scripts/create-databases.ps1`: obtém os segredos e executa o SQL em uma tarefa/executor com acesso de rede ao RDS.
- `scripts/create-databases.sh`: equivalente Bash de `create-databases.ps1`.
