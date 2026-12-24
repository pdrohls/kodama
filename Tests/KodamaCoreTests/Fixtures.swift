import Foundation
@testable import KodamaCore

/// Sites públicos usados para medir a busca e as tags.
let library: [Bookmark] = """
Holosticker|Estúdio de adesivos holográficos: você sobe a arte e exporta um adesivo realista em PNG|Tool,Graphic|holosticker.dev
before|Diretório curado de inspiração de design para App Store: screenshots, onboarding, paywalls|Inspiration,Reference,Mobile,UI|before.click
Cobalt|Baixa áudio e vídeo (MP3 e MP4) de forma simples|Tool,Video|cobalt.tools
Timeboxing (Asana)|Artigo sobre a técnica de timeboxing|Article|asana.com
WhatFont (extensão)|Extensões de navegador para identificar fontes de um site|Font,Tool|toolfolio.io
Admire the Web|Galeria de sites bem desenhados|Inspiration|admiretheweb.com
Gupy: guia de ATS|Como funcionam os sistemas de triagem de currículo|Resume,Article,Job|gupy.io
Clay|Site de agência de design e UX|Agency,Inspiration|clay.global
Footer Design|Galeria de footers de sites|Inspiration,UI|footer.design
BulkImageConvert|Converte vários formatos de imagem em lote|Tool,Image|bulkimageconvert.com
Startup Jobs|Vagas em startups no mundo todo|Job,Vagas|startup.jobs
Rebrand Gallery|Inspiração de identidade visual|Logo,Inspiration|rebrand.gallery
Mobbin|Biblioteca de telas e fluxos de apps web e mobile|Inspiration,UI,UX,Mobile|mobbin.com
Background Supply|Fundos gerados por IA|AI,Image,Resource|background.supply
iLovePDF|Comprime e edita PDF online|Tool|ilovepdf.com
VagasUX|Vagas de UX e design no Brasil|Job,Vagas|vagasux.com.br
Framer Motion (docs)|Documentação de animação do Framer Motion|Framer,Animation,Code|framer.com
Modelos de currículo (UPenn)|Exemplos de currículo para estudantes|Resume,Reference|careerservices.upenn.edu
Saint11: tutoriais de pixel art|Tutoriais de pixel art do Pedro Medeiros|Game,Course,Article|saint11.org
Dark Design|Galeria de sites com tema escuro|Inspiration,UI|dark.design
Figcomponents|Biblioteca grátis de componentes para Figma|Figma,Resource,UI|figcomponents.com
IOS Icon Gallery|Galeria de ícones de apps iOS, por cor|Icon,Reference|iosicongallery.com
Animated Icons|Ícones animados open source|Icon,Animation|icons.pqoqubbw.dev
Resource Boy|Recursos e mockups grátis|Resource,Mockup|resourceboy.com
Stills|Imagens com pesquisa por cor|Color,Image|stills.com
JC Decaux|Mockups Brasileiros|Mockup|mockupstock.jcdecaux.com.br
Texture Labs|Texturas grátis|Image|texturelabs.org
Super Color Palette|Paleta de cores com shift|Color|supercolorpalette.com
Gerador de Pattern|Gerador de padrões SVG|Resource,Pattern,Tool|nucleoapp.com
UI Colors|Gera uma escala de cores a partir de uma cor|Color,Tool|uicolors.app
Paaatterns|Coleção de padrões|Pattern|products.ls.graphics
Mockuuups Studio|Mockups de dispositivos|Mockup,Resource|mockuuups.studio
Colorkit|Paletas de cores|Color|colorkit.co
Phosphor Icons|Ícones arredondados, grátis|Icon|phosphoricons.com
Maneken|Mockups de arrastar e soltar|Mockup,Tool|maneken.app
Lucide|Biblioteca de ícones open source|Icon,Code|lucide.dev
fffuel|Geradores de SVG, ferramentas de cor e de web design|Pattern,Tool,Color|fffuel.co
Shader Gradient|Gradientes animados em 3D (link com a configuração salva)|Color,Animation,3D,Tool|shadergradient.co
Hero Patterns|Padrões SVG repetíveis|Pattern|heropatterns.com
""".split(separator: "\n").map { line in
    let parts = line.split(separator: "|").map(String.init)
    return Bookmark(id: parts[0], name: parts[0], description: parts[1],
                    tags: parts[2].split(separator: ",").map(String.init), link: URL(string: "https://" + parts[3])!)
}
let allTags = Set(library.flatMap(\.tags)).sorted()
