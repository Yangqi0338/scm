package com.newzkl.platform.app.scm;

import com.newzkl.platform.base.common.ddd.infrastructure.rpc.FacadeContractValidator;
import org.junit.jupiter.api.Test;
import org.springframework.core.io.Resource;
import org.springframework.core.io.support.PathMatchingResourcePatternResolver;
import org.springframework.core.type.classreading.CachingMetadataReaderFactory;
import org.springframework.core.type.classreading.MetadataReaderFactory;

import java.io.IOException;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * facade 契约全量扫描
 *
 * <p>启动期校验只覆盖被 {@code @RpcReference} 注入的 facade 与已创建的 bean; 本测试扫描入口 classpath 下全部
 * {@code com.newzkl} 类, 对无 consumer 的 facade 同样校验入参签名, 并校验任意类的 facade 字段注入方式</p>
 *
 * @author KC
 */
class FacadeContractScanTest {

    private static final String PATTERN = "classpath*:com/newzkl/**/*.class";

    @Test
    void allFacadeContractsCompliant() throws IOException {
        Set<Class<?>> classes = loadClasses();
        List<String> violations = new ArrayList<>();
        int facadeCount = 0;
        for (Class<?> clazz : classes) {
            if (FacadeContractValidator.isFacade(clazz)) {
                facadeCount++;
                collect(violations, () -> FacadeContractValidator.checkSignature(clazz));
            }
            Field[] fields;
            try {
                fields = clazz.getDeclaredFields();
            } catch (LinkageError e) {
                continue;
            }
            for (Field field : fields) {
                collect(violations, () -> FacadeContractValidator.checkInjection("scan", field));
            }
        }
        assertThat(facadeCount).as("扫描到的 facade 数").isGreaterThan(0);
        assertThat(violations).as("facade 契约违规").isEmpty();
    }

    /**
     * 执行校验并收集违规信息
     *
     * @param violations 违规信息
     * @param check      校验动作
     */
    private static void collect(List<String> violations, Runnable check) {
        try {
            check.run();
        } catch (IllegalStateException e) {
            violations.add(e.getMessage());
        }
    }

    /**
     * 不初始化地加载 classpath 下全部本公司类
     *
     * @return 可加载的类, 依赖缺失的跳过
     * @throws IOException 读取 classpath 失败
     */
    private static Set<Class<?>> loadClasses() throws IOException {
        PathMatchingResourcePatternResolver resolver = new PathMatchingResourcePatternResolver();
        MetadataReaderFactory readerFactory = new CachingMetadataReaderFactory(resolver);
        ClassLoader loader = FacadeContractScanTest.class.getClassLoader();
        Set<Class<?>> classes = new LinkedHashSet<>();
        for (Resource resource : resolver.getResources(PATTERN)) {
            String className = readerFactory.getMetadataReader(resource).getClassMetadata().getClassName();
            try {
                classes.add(Class.forName(className, false, loader));
            } catch (ClassNotFoundException | LinkageError e) {
                // 可选依赖缺失的类不在本次校验范围
            }
        }
        return classes;
    }
}
