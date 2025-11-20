import uvicorn
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
import json
from typing import List, Dict, Any, Optional
from tooluniverse import ToolUniverse
import asyncio
from concurrent.futures import ThreadPoolExecutor
import logging

# 配置日志
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

app = FastAPI(title="ToolUniverse Medical Search Server")

class SearchRequest(BaseModel):
    query: str
    topk: int = 3
    sources: Optional[List[str]] = None  # 指定搜索源
    include_full_text: bool = False      # 是否包含全文

class SearchResult(BaseModel):
    id: str
    contents: str
    score: float = 1.0
    source: str = ""
    metadata: Dict[str, Any] = {}

class SearchResponse(BaseModel):
    results: List[SearchResult]
    total_sources_searched: int = 0
    execution_time: float = 0.0

class MedicalToolUniverseSearchServer:
    def __init__(self):
        """初始化医疗 ToolUniverse 搜索服务器"""
        self.tu = ToolUniverse()
        print("Loading ToolUniverse tools...")
        self.tu.load_tools()
        print(f"✅ Loaded {len(self.tu.all_tools)} tools successfully!")
        
        # 定义可用的医疗搜索工具
        self.medical_search_tools = {
            "nice": "NICE_Clinical_Guidelines_Search",
            "who": "WHO_Guidelines_Search", 
            "pubmed": "PubMed_Guidelines_Search",
            "europe_pmc": "EuropePMC_Guidelines_Search",
            "trip": "TRIP_Database_Guidelines_Search",
            "openalex": "OpenAlex_Guidelines_Search"
        }
        
        # 全文提取工具
        self.full_text_tools = {
            "nice": "NICE_Guideline_Full_Text",
            "who": "WHO_Guideline_Full_Text"
        }
        
        # 验证工具是否可用
        available_tools = set(self.tu.all_tools.keys())
        self.available_search_tools = {
            k: v for k, v in self.medical_search_tools.items() 
            if v in available_tools
        }
        self.available_full_text_tools = {
            k: v for k, v in self.full_text_tools.items() 
            if v in available_tools
        }
        
        print(f"Available medical search tools: {list(self.available_search_tools.keys())}")
        print(f"Available full-text tools: {list(self.available_full_text_tools.keys())}")
        
        # 线程池执行器用于并行搜索
        self.executor = ThreadPoolExecutor(max_workers=6)
    
    def search_single_source(self, tool_name: str, query: str, limit: int = 3) -> List[Dict]:
        """在单个数据源中搜索"""
        try:
            logger.info(f"Searching {tool_name} for query: {query}")
            
            # 构造搜索参数
            search_args = {"query": query, "limit": limit}
            
            # 对于 OpenAlex，可以添加年份过滤
            if "OpenAlex" in tool_name:
                search_args["year_from"] = 2020  # 只搜索2020年后的文献
            
            result = self.tu.run({
                "name": tool_name,
                "arguments": search_args
            })
            
            if isinstance(result, list):
                return result
            elif isinstance(result, dict) and 'results' in result:
                return result['results']
            else:
                logger.warning(f"Unexpected result format from {tool_name}: {type(result)}")
                return []
                
        except Exception as e:
            logger.error(f"Error searching {tool_name}: {e}")
            return []
    
    def extract_full_text(self, source: str, url: str) -> Optional[Dict]:
        """提取全文内容"""
        if source not in self.available_full_text_tools:
            return None
            
        try:
            tool_name = self.available_full_text_tools[source]
            logger.info(f"Extracting full text from {source}: {url}")
            
            result = self.tu.run({
                "name": tool_name,
                "arguments": {"url": url}
            })
            
            return result if isinstance(result, dict) else None
            
        except Exception as e:
            logger.error(f"Error extracting full text from {source}: {e}")
            return None
    
    async def search_medical_guidelines(
        self, 
        query: str, 
        topk: int = 3, 
        sources: List[str] = None,
        include_full_text: bool = False
    ) -> List[Dict[str, Any]]:
        """
        搜索医疗指南
        
        Args:
            query: 搜索查询
            topk: 每个源返回的结果数量
            sources: 指定搜索的数据源列表
            include_full_text: 是否包含全文提取
        """
        import time
        start_time = time.time()
        
        # 确定要搜索的源
        if sources:
            search_sources = {k: v for k, v in self.available_search_tools.items() if k in sources}
        else:
            search_sources = self.available_search_tools
        
        if not search_sources:
            logger.warning("No valid search sources specified")
            return []
        
        # 并行搜索多个数据源
        loop = asyncio.get_event_loop()
        search_tasks = []
        
        for source_key, tool_name in search_sources.items():
            task = loop.run_in_executor(
                self.executor,
                self.search_single_source,
                tool_name,
                query,
                topk
            )
            search_tasks.append((source_key, task))
        
        # 收集搜索结果
        all_results = []
        sources_searched = 0
        
        for source_key, task in search_tasks:
            try:
                search_results = await task
                sources_searched += 1
                
                for idx, item in enumerate(search_results):
                    # 格式化搜索结果
                    formatted_result = self._format_search_result(
                        source_key, item, idx, query
                    )
                    
                    # 如果需要全文且该源支持全文提取
                    if include_full_text and source_key in self.available_full_text_tools:
                        if 'url' in item:
                            full_text_data = self.extract_full_text(source_key, item['url'])
                            if full_text_data:
                                formatted_result = self._merge_full_text(
                                    formatted_result, full_text_data
                                )
                    
                    all_results.append(formatted_result)
                    
            except Exception as e:
                logger.error(f"Error processing results from {source_key}: {e}")
        
        # 按相关性排序（简单版本：按源的权重和位置）
        scored_results = self._score_and_rank_results(all_results, query)
        
        execution_time = time.time() - start_time
        logger.info(f"Search completed in {execution_time:.2f}s, {sources_searched} sources, {len(scored_results)} results")
        
        return {
            "results": scored_results[:topk * len(search_sources)],
            "total_sources_searched": sources_searched,
            "execution_time": execution_time
        }
    
    def _format_search_result(self, source: str, item: Dict, idx: int, query: str) -> Dict:
        """格式化单个搜索结果"""
        # 提取标题
        title = item.get('title', item.get('name', 'Unknown Title'))
        
        # 提取摘要/描述
        content_fields = ['summary', 'abstract', 'description', 'overview']
        content = ""
        for field in content_fields:
            if field in item and item[field]:
                content = item[field]
                break
        
        # 构造完整内容
        full_content = f"**{title}**\n\n"
        full_content += f"**Source:** {source.upper()}\n"
        full_content += f"**Query:** {query}\n\n"
        
        if content:
            full_content += f"**Content:**\n{content}\n\n"
        
        # 添加元数据
        metadata = {
            "source": source,
            "title": title,
            "url": item.get('url', ''),
            "original_item": item
        }
        
        # 添加特定字段
        if 'pmid' in item:
            metadata['pmid'] = item['pmid']
            full_content += f"**PMID:** {item['pmid']}\n"
        
        if 'doi' in item:
            metadata['doi'] = item['doi']
            full_content += f"**DOI:** {item['doi']}\n"
        
        if 'authors' in item and item['authors']:
            authors = item['authors'][:3]  # 前3个作者
            full_content += f"**Authors:** {', '.join(authors)}\n"
        
        if 'publication_date' in item:
            full_content += f"**Date:** {item['publication_date']}\n"
        
        if 'cited_by_count' in item:
            full_content += f"**Citations:** {item['cited_by_count']}\n"
        
        if item.get('url'):
            full_content += f"**URL:** {item['url']}\n"
        
        return {
            "id": f"{source}_{idx}_{hash(title) % 10000}",
            "contents": full_content,
            "score": 1.0 - (idx * 0.1),
            "source": source,
            "metadata": metadata
        }
    
    def _merge_full_text(self, search_result: Dict, full_text_data: Dict) -> Dict:
        """合并全文数据到搜索结果中"""
        content = search_result["contents"]
        
        # 添加全文内容
        if 'full_text' in full_text_data:
            content += f"\n\n**Full Text ({full_text_data.get('full_text_length', 0):,} chars):**\n"
            content += full_text_data['full_text'][:2000]  # 限制长度
            if len(full_text_data['full_text']) > 2000:
                content += "...\n[Content truncated for display]"
        
        if 'main_content' in full_text_data:
            content += f"\n\n**Main Content ({full_text_data.get('content_length', 0):,} chars):**\n"
            content += full_text_data['main_content'][:2000]
            if len(full_text_data['main_content']) > 2000:
                content += "...\n[Content truncated for display]"
        
        # 添加推荐
        if 'recommendations' in full_text_data and full_text_data['recommendations']:
            content += f"\n\n**Key Recommendations ({len(full_text_data['recommendations'])}):**\n"
            for i, rec in enumerate(full_text_data['recommendations'][:5]):
                content += f"{i+1}. {rec}\n"
        
        # 添加关键事实
        if 'key_facts' in full_text_data and full_text_data['key_facts']:
            content += f"\n\n**Key Facts:**\n"
            for fact in full_text_data['key_facts'][:5]:
                content += f"• {fact}\n"
        
        # 添加PDF链接
        if full_text_data.get('has_pdf') and full_text_data.get('pdf_download_url'):
            content += f"\n\n**PDF Download:** {full_text_data['pdf_download_url']}"
        
        search_result["contents"] = content
        search_result["metadata"]["full_text_extracted"] = True
        search_result["metadata"]["full_text_data"] = full_text_data
        
        return search_result
    
    def _score_and_rank_results(self, results: List[Dict], query: str) -> List[Dict]:
        """对结果进行评分和排序"""
        # 源权重
        source_weights = {
            "nice": 1.0,      # NICE 官方指南权重最高
            "who": 0.9,       # WHO 国际指南
            "pubmed": 0.8,    # PubMed 同行评议
            "trip": 0.7,      # TRIP 循证医学
            "europe_pmc": 0.6, # Europe PMC
            "openalex": 0.5   # OpenAlex 学术数据库
        }
        
        query_lower = query.lower()
        
        for result in results:
            base_score = result["score"]
            source = result["source"]
            title = result["metadata"].get("title", "").lower()
            content = result["contents"].lower()
            
            # 源权重
            source_weight = source_weights.get(source, 0.5)
            
            # 标题匹配加分
            title_bonus = 0.2 if any(word in title for word in query_lower.split()) else 0
            
            # 内容相关性加分（简单关键词匹配）
            content_bonus = sum(0.1 for word in query_lower.split() if word in content)
            content_bonus = min(content_bonus, 0.3)  # 最多加0.3
            
            # 引用数加分
            citations = result["metadata"]["original_item"].get("cited_by_count", 0)
            citation_bonus = min(citations / 1000, 0.2) if citations else 0
            
            # 全文加分
            full_text_bonus = 0.1 if result["metadata"].get("full_text_extracted") else 0
            
            # 计算最终分数
            final_score = (base_score * source_weight + 
                          title_bonus + content_bonus + citation_bonus + full_text_bonus)
            
            result["score"] = final_score
        
        # 按分数排序
        return sorted(results, key=lambda x: x["score"], reverse=True)

# 全局服务器实例
search_server = None

@app.post("/retrieve", response_model=SearchResponse)
async def retrieve(request: SearchRequest):
    """Search-R1 调用的标准检索接口"""
    if search_server is None:
        raise HTTPException(status_code=500, detail="Search server not initialized")
    
    try:
        search_data = await search_server.search_medical_guidelines(
            query=request.query,
            topk=request.topk,
            sources=request.sources,
            include_full_text=request.include_full_text
        )
        
        search_results = [
            SearchResult(
                id=result["id"],
                contents=result["contents"], 
                score=result["score"],
                source=result["source"],
                metadata=result["metadata"]
            )
            for result in search_data["results"]
        ]
        
        return SearchResponse(
            results=search_results,
            total_sources_searched=search_data["total_sources_searched"],
            execution_time=search_data["execution_time"]
        )
        
    except Exception as e:
        logger.error(f"Search failed: {e}")
        raise HTTPException(status_code=500, detail=f"Search failed: {str(e)}")

@app.get("/health")
async def health_check():
    return {
        "status": "healthy", 
        "available_search_tools": len(search_server.available_search_tools) if search_server else 0,
        "available_full_text_tools": len(search_server.available_full_text_tools) if search_server else 0
    }

@app.get("/sources")
async def list_sources():
    """列出可用的医疗数据源"""
    if search_server is None:
        raise HTTPException(status_code=500, detail="Search server not initialized")
    
    sources_info = []
    
    # 搜索工具信息
    source_descriptions = {
        "nice": "UK NICE official clinical guidelines",
        "who": "WHO international health guidelines", 
        "pubmed": "PubMed peer-reviewed guidelines with abstracts",
        "europe_pmc": "Europe PMC guidelines and research",
        "trip": "TRIP evidence-based medicine database",
        "openalex": "OpenAlex scholarly database with citations"
    }
    
    for source_key, tool_name in search_server.available_search_tools.items():
        sources_info.append({
            "key": source_key,
            "name": tool_name,
            "description": source_descriptions.get(source_key, "Medical guideline source"),
            "supports_full_text": source_key in search_server.available_full_text_tools
        })
    
    return {
        "sources": sources_info,
        "total_count": len(sources_info)
    }

@app.post("/search_demo")
async def search_demo(query: str = "diabetes", sources: str = "nice,who,pubmed"):
    """演示搜索功能"""
    source_list = sources.split(",") if sources else None
    
    search_data = await search_server.search_medical_guidelines(
        query=query,
        topk=2,
        sources=source_list,
        include_full_text=True
    )
    
    return {
        "query": query,
        "sources_requested": source_list,
        "sources_searched": search_data["total_sources_searched"],
        "execution_time": f"{search_data['execution_time']:.2f}s",
        "results_count": len(search_data["results"]),
        "sample_results": [
            {
                "id": r["id"],
                "source": r["source"], 
                "score": round(r["score"], 3),
                "title": r["metadata"]["title"],
                "content_length": len(r["contents"]),
                "has_full_text": r["metadata"].get("full_text_extracted", False)
            }
            for r in search_data["results"][:3]
        ]
    }

def main():
    import argparse
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8000, help="Server port")
    parser.add_argument("--host", default="127.0.0.1", help="Server host")
    
    args = parser.parse_args()
    
    global search_server
    search_server = MedicalToolUniverseSearchServer()
    
    print(f"Starting Medical ToolUniverse search server on {args.host}:{args.port}")
    print(f"Available search sources: {list(search_server.available_search_tools.keys())}")
    print(f"Full-text extraction: {list(search_server.available_full_text_tools.keys())}")
    
    uvicorn.run(app, host=args.host, port=args.port)

if __name__ == "__main__":
    main()