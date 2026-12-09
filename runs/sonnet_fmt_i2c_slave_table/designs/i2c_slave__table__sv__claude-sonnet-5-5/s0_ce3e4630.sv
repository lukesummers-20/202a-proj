module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= s2;
                    cnt <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
            end
        end
    end
endmodule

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
        S_IDLE, S_RX, S_ACKW, S_ACKD, S_TX, S_MACKW, S_MACKF
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & sda_p & ~sda_f;
        stop_c   = scl_f & scl_p & ~sda_p & sda_f;
    end

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [2:0] bitcnt;
    logic       addr_phase, first, is_read, ack, m_ack;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    logic [7:0] rx_byte;
    always_comb rx_byte = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        scl_p <= scl_f;
        sda_p <= sda_f;
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
            ptr        <= 8'h00;
            shreg      <= 8'h00;
            bitcnt     <= 3'd0;
            addr_phase <= 1'b1;
            first      <= 1'b1;
            is_read    <= 1'b0;
            ack        <= 1'b0;
            m_ack      <= 1'b0;
            scl_p      <= 1'b1;
            sda_p      <= 1'b1;
        end else if (start_c) begin
            state      <= S_RX;
            sda_o      <= 1'b1;
            bitcnt     <= 3'd0;
            addr_phase <= 1'b1;
            first      <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: sda_o <= 1'b1;
                S_RX: begin
                    if (scl_rise) begin
                        shreg <= rx_byte;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            state  <= S_ACKW;
                            if (addr_phase) begin
                                addr_phase <= 1'b0;
                                if (rx_byte[7:1] == 7'h3C) begin
                                    ack     <= 1'b1;
                                    is_read <= rx_byte[0];
                                end else begin
                                    ack <= 1'b0;
                                end
                            end else begin
                                ack <= 1'b1;
                                if (first) begin
                                    first <= 1'b0;
                                    ptr   <= rx_byte;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: reg0_o <= rx_byte;
                                        8'd1: reg1_o <= rx_byte;
                                        8'd2: reg2_o <= rx_byte;
                                        8'd3: reg3_o <= rx_byte;
                                        default: ;
                                    endcase
                                end
                            end
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end
                S_ACKW: begin
                    if (scl_fall) begin
                        if (ack) begin
                            sda_o <= 1'b0;
                            state <= S_ACKD;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end
                S_ACKD: begin
                    if (scl_fall) begin
                        bitcnt <= 3'd0;
                        if (is_read) begin
                            shreg <= rdata;
                            sda_o <= rdata[7];
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end
                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 3'd7) begin
                            sda_o  <= 1'b1;
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 3'd0;
                            state  <= S_MACKW;
                        end else begin
                            shreg  <= {shreg[6:0], 1'b0};
                            sda_o  <= shreg[6];
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end
                S_MACKW: begin
                    sda_o <= 1'b1;
                    if (scl_rise) begin
                        m_ack <= ~sda_f;
                        state <= S_MACKF;
                    end
                end
                S_MACKF: begin
                    if (scl_fall) begin
                        if (m_ack) begin
                            shreg  <= rdata;
                            sda_o  <= rdata[7];
                            bitcnt <= 3'd0;
                            state  <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end
                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end
endmodule
