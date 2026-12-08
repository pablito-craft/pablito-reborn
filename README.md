# Pablito Reborn

Modpack para Minecraft 1.21.1 com NeoForge 21.1.268. Atualiza sozinho a cada vez que o jogo é iniciado.

## Instalação automática (Windows)

Com o XMCL 0.75.0 ou mais novo **aberto**, rode no PowerShell:

```powershell
irm https://raw.githubusercontent.com/pablito-craft/pablito-reborn/main/install.ps1 -OutFile "$env:TEMP\pablito-reborn.ps1"
powershell -ExecutionPolicy Bypass -File "$env:TEMP\pablito-reborn.ps1"
```

O XMCL reinicia durante a instalação. Se não houver Java 21, ele baixa o da Mojang.

## Instalação manual (uma vez só)

1. Crie uma instância vazia com Minecraft **1.21.1**, NeoForge **21.1.268** e Java **21**.
2. Baixe o [packwiz-installer-bootstrap.jar](https://github.com/packwiz/packwiz-installer-bootstrap/releases/latest) e o [packwiz-installer.jar](https://github.com/packwiz/packwiz-installer/releases/latest) e coloque os dois na pasta da instância.
3. Nas configurações da instância, em inicialização, preencha o comando antes de iniciar:

   ```
   java -jar packwiz-installer-bootstrap.jar --bootstrap-no-update https://raw.githubusercontent.com/pablito-craft/pablito-reborn/main/pack.toml
   ```

   Se não houver Java no sistema, troque `java` pelo caminho completo do Java 21 instalado pelo XMCL.
4. Inicie o jogo. Os mods são baixados antes de ele abrir.
