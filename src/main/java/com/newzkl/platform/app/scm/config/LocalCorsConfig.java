package com.newzkl.platform.app.scm.config;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.boot.web.servlet.FilterRegistrationBean;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.Ordered;
import org.springframework.web.cors.CorsConfiguration;
import org.springframework.web.cors.UrlBasedCorsConfigurationSource;
import org.springframework.web.filter.CorsFilter;

import java.util.List;

/**
 * 本地开发跨域配置
 *
 * <p>部署环境的跨域响应头由网关统一回写, 本地直连 servlet 应用时没有网关,
 * 经 local.cors.enabled 打开后由 {@link CorsFilter} 应答 OPTIONS 预检并补充跨域响应头
 *
 * @author Reach
 */
@Configuration
@ConditionalOnProperty(prefix = "local.cors", name = "enabled", havingValue = "true")
public class LocalCorsConfig {

    /**
     * 本地跨域过滤器
     *
     * <p>顺序须早于 SaServletFilter(-100), OPTIONS 预检由 {@link CorsFilter} 直接应答,
     * 不进入鉴权链路; 测试/生产未配置 local.cors.enabled 时不装配, 避免与网关重复写跨域头
     *
     * @return 过滤器注册 bean
     */
    @Bean
    public FilterRegistrationBean<CorsFilter> localCorsFilter() {
        CorsConfiguration configuration = new CorsConfiguration();
        // 需携带 cookie 时不能用 setAllowedOrigins("*"), 用 origin patterns 按请求回显
        configuration.setAllowedOriginPatterns(List.of("*"));
        configuration.setAllowedMethods(List.of("*"));
        configuration.setAllowedHeaders(List.of("*"));
        configuration.setAllowCredentials(true);
        configuration.setMaxAge(3600L);
        UrlBasedCorsConfigurationSource source = new UrlBasedCorsConfigurationSource();
        source.registerCorsConfiguration("/**", configuration);
        FilterRegistrationBean<CorsFilter> registration = new FilterRegistrationBean<>(new CorsFilter(source));
        registration.setOrder(Ordered.HIGHEST_PRECEDENCE + 10);
        return registration;
    }
}
