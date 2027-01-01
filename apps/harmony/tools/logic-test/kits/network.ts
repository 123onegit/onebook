// @kit.NetworkKit 模拟：请求交给测试里注册的 globalThis.__mockFetch
export namespace http {
  export enum RequestMethod {
    OPTIONS = 'OPTIONS',
    GET = 'GET',
    HEAD = 'HEAD',
    POST = 'POST',
    PUT = 'PUT',
    DELETE = 'DELETE',
    TRACE = 'TRACE',
    CONNECT = 'CONNECT'
  }

  export enum HttpDataType {
    STRING = 0,
    OBJECT = 1,
    ARRAY_BUFFER = 2
  }

  export interface HttpRequestOptions {
    method?: RequestMethod | string;
    header?: Object;
    extraData?: string | Object | ArrayBuffer;
    expectDataType?: HttpDataType;
    connectTimeout?: number;
    readTimeout?: number;
    usingCache?: boolean;
  }

  export interface HttpResponse {
    responseCode?: number | Object;
    header?: Object;
    result?: string | Object | ArrayBuffer;
  }

  export interface HttpRequest {
    request(url: string, options?: HttpRequestOptions): Promise<HttpResponse>;
    destroy(): void;
  }

  export function createHttp(): HttpRequest {
    return {
      request: async (url: string, options?: HttpRequestOptions): Promise<HttpResponse> => {
        const g = globalThis as any;
        if (typeof g.__mockFetch !== 'function') {
          throw new Error('mock fetch not installed');
        }
        return await g.__mockFetch(url, options);
      },
      destroy: (): void => {
      }
    };
  }
}
