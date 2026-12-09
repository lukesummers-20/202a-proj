module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_ADDR  = 3'd1,
        S_WPTR  = 3'd2,
        S_WDATA = 3'd3,
        S_RDATA = 3'd4
    } state_t;

    state_t mode;

    // input synchronizers and glitch filters
    logic scl_s, sda_s;
    logic [4:0] scl_h, sda_h;
    logic scl_f, sda_f, scl_p, sda_p;

    logic [4:0] scl_h_n, sda_h_n;
    assign scl_h_n = {scl_h[3:0], scl_s};
    assign sda_h_n = {sda_h[3:0], sda_s};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s <= 1'b1;
            sda_s <= 1'b1;
            scl_h <= 5'b11111;
            sda_h <= 5'b11111;
            scl_f <= 1'b1;
            sda_f <= 1'b1;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_s <= scl;
            sda_s <= sda_i;
            scl_h <= scl_h_n;
            sda_h <= sda_h_n;
            if (scl_h_n == 5'b11111)      scl_f <= 1'b1;
            else if (scl_h_n == 5'b00000) scl_f <= 1'b0;
            if (sda_h_n == 5'b11111)      sda_f <= 1'b1;
            else if (sda_h_n == 5'b00000) sda_f <= 1'b0;
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic start_c, stop_c, scl_rise, scl_fall;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;

    logic [7:0] r0, r1, r2, r3;
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       dir;
    logic       m_nack;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] rd_byte;
    always_comb begin
        case (ptr)
            8'd0: rd_byte = r0;
            8'd1: rd_byte = r1;
            8'd2: rd_byte = r2;
            8'd3: rd_byte = r3;
            8'd4: rd_byte = reg4_i;
            8'd5: rd_byte = reg5_i;
            8'd6: rd_byte = reg6_i;
            8'd7: rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    logic [7:0] cur_byte;
    assign cur_byte = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            mode   <= S_IDLE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            ptr    <= 8'd0;
            shreg  <= 8'd0;
            sh     <= 8'd0;
            dir    <= 1'b0;
            m_nack <= 1'b0;
            r0     <= 8'd0;
            r1     <= 8'd0;
            r2     <= 8'd0;
            r3     <= 8'd0;
        end else begin
            if (start_c) begin
                mode  <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                mode  <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (mode != S_IDLE) begin
                    cnt <= cnt + 4'd1;
                end
                case (mode)
                    S_ADDR: begin
                        if (cnt < 4'd8) shreg <= cur_byte;
                        if (cnt == 4'd7) begin
                            if (cur_byte[7:1] == 7'h3C) begin
                                dir <= cur_byte[0];
                            end else begin
                                mode <= S_IDLE;
                            end
                        end
                    end
                    S_WPTR: begin
                        if (cnt < 4'd8) shreg <= cur_byte;
                        if (cnt == 4'd7) ptr <= cur_byte;
                    end
                    S_WDATA: begin
                        if (cnt < 4'd8) shreg <= cur_byte;
                        if (cnt == 4'd7) begin
                            ptr <= ptr + 8'd1;
                            if (ptr[7:2] == 6'd0) begin
                                case (ptr[1:0])
                                    2'd0: r0 <= cur_byte;
                                    2'd1: r1 <= cur_byte;
                                    2'd2: r2 <= cur_byte;
                                    default: r3 <= cur_byte;
                                endcase
                            end
                        end
                    end
                    S_RDATA: begin
                        if (cnt == 4'd7) ptr <= ptr + 8'd1;
                        if (cnt == 4'd8) m_nack <= sda_f;
                    end
                    default: begin
                    end
                endcase
            end else if (scl_fall) begin
                case (mode)
                    S_ADDR, S_WPTR, S_WDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            if (mode == S_ADDR) begin
                                if (dir) begin
                                    mode  <= S_RDATA;
                                    sda_o <= rd_byte[7];
                                    sh    <= {rd_byte[6:0], 1'b0};
                                end else begin
                                    mode <= S_WPTR;
                                end
                            end else if (mode == S_WPTR) begin
                                mode <= S_WDATA;
                            end
                        end
                    end
                    S_RDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (m_nack) begin
                                mode  <= S_IDLE;
                                sda_o <= 1'b1;
                            end else begin
                                sda_o <= rd_byte[7];
                                sh    <= {rd_byte[6:0], 1'b0};
                            end
                        end else if (cnt != 4'd0) begin
                            sda_o <= sh[7];
                            sh    <= {sh[6:0], 1'b0};
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
